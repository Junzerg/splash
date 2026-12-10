use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use tokio::sync::oneshot;

use super::{Error, Result, Sessions};
use crate::acp::actor::{SessionCmd, Status, SteerOutcome};
use crate::store;

const QUEUE_LIMIT: usize = 10;
pub(super) const SLASH_WHILE_BUSY: &str =
    "Slash commands can be sent once the current turn finishes.";

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, specta::Type)]
pub struct QueuedPrompt {
    pub id: String,
    pub text: String,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, specta::Type)]
pub struct PromptEdit {
    pub id: String,
    pub token: String,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "snake_case")]
pub enum QueuePhase {
    #[default]
    Waiting,
    Paused,
    Sending,
    Unconfirmed,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize, specta::Type)]
pub struct PromptQueue {
    pub items: Vec<QueuedPrompt>,
    pub phase: QueuePhase,
    pub editing: Option<PromptEdit>,
}

impl PromptQueue {
    pub(super) fn recover(json: &str) -> Result<Self> {
        let mut queue: Self =
            serde_json::from_str(json).map_err(|error| Error::Store(error.to_string()))?;
        queue.phase = match queue.phase {
            QueuePhase::Sending | QueuePhase::Unconfirmed => QueuePhase::Unconfirmed,
            _ => QueuePhase::Paused,
        };
        queue.editing = None;
        Ok(queue)
    }

    fn batch(&self) -> String {
        if let [item] = self.items.as_slice() {
            return item.text.clone();
        }
        self.items
            .iter()
            .enumerate()
            .map(|(index, item)| format!("{}. {}", index + 1, item.text))
            .collect::<Vec<_>>()
            .join("\n\n")
    }

    fn add(&mut self, text: String) -> Result<()> {
        if self.items.len() >= QUEUE_LIMIT {
            return Err(Error::Other(
                "This session already has 10 queued messages.".into(),
            ));
        }
        self.items.push(QueuedPrompt {
            id: store::new_id("prompt"),
            text,
        });
        Ok(())
    }

    fn edit_index(&self, token: &str) -> Result<usize> {
        self.editing
            .as_ref()
            .filter(|edit| edit.token == token)
            .and_then(|edit| self.items.iter().position(|item| item.id == edit.id))
            .ok_or(Error::NotFound("This queued edit is no longer open."))
    }
}

#[derive(Deserialize, specta::Type)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum QueueAction {
    Add { text: String },
    Edit { item: String },
    Save { token: String, text: String },
    CancelEdit { token: String },
    Withdraw { item: String },
    Resume,
}

#[derive(Clone, Copy, Serialize, specta::Type)]
#[serde(rename_all = "snake_case")]
pub enum SteerDelivery {
    Steered,
    Queued,
}

fn checked_text(text: &str) -> Result<String> {
    let text = text.trim();
    if text.starts_with('/') {
        return Err(Error::Other(SLASH_WHILE_BUSY.into()));
    }
    if text.is_empty() {
        return Err(Error::Other("Enter a message first.".into()));
    }
    Ok(text.to_string())
}

impl Sessions {
    pub(super) fn prompt_queue(&self, id: &str) -> PromptQueue {
        self.prompt_queues
            .lock()
            .get(id)
            .cloned()
            .unwrap_or_default()
    }

    fn check_writable(&self, id: &str) -> Result<()> {
        let record = self.record(id)?;
        if record.archived || record.source.deleted {
            return Err(Error::Other("Archived sessions are read-only.".into()));
        }
        Ok(())
    }

    async fn save_prompt_queue(&self, id: &str, queue: PromptQueue) -> Result<()> {
        let json = (!queue.items.is_empty())
            .then(|| serde_json::to_string(&queue))
            .transpose()
            .map_err(|error| Error::Store(error.to_string()))?;
        self.store()
            .await?
            .set_pending_prompts(id, json.as_deref())
            .await?;
        self.publish_prompt_queue(id, queue);
        Ok(())
    }

    fn publish_prompt_queue(&self, id: &str, queue: PromptQueue) {
        {
            let mut queues = self.prompt_queues.lock();
            if queue.items.is_empty() {
                queues.remove(id);
            } else {
                queues.insert(id.into(), queue);
            }
        }
        self.emit(id);
    }

    pub async fn update_prompt_queue(
        self: &Arc<Self>,
        id: &str,
        action: QueueAction,
    ) -> Result<()> {
        let _guard = self.queue_lock.lock().await;
        self.store().await?;
        self.check_writable(id)?;
        let mut queue = self.prompt_queue(id);
        if queue.phase == QueuePhase::Sending {
            return Err(Error::Other("These queued messages are being sent.".into()));
        }
        match action {
            QueueAction::Add { text } => {
                queue.add(checked_text(&text)?)?;
                let can_wait = self.live.lock().get(id).is_some_and(|live| {
                    live.queue_ready
                        || matches!(live.status, Status::Running | Status::AwaitingPermission)
                });
                if !can_wait && queue.phase == QueuePhase::Waiting {
                    queue.phase = QueuePhase::Paused;
                }
            }
            QueueAction::Edit { item } => {
                if queue.editing.is_some() {
                    return Err(Error::Other("Finish the open edit first.".into()));
                }
                if !queue.items.iter().any(|queued| queued.id == item) {
                    return Err(Error::NotFound("This queued message is no longer waiting."));
                }
                queue.editing = Some(PromptEdit {
                    id: item,
                    token: store::new_id("edit"),
                });
            }
            QueueAction::Save { token, text } => {
                let index = queue.edit_index(&token)?;
                queue.items[index].text = checked_text(&text)?;
                queue.editing = None;
            }
            QueueAction::CancelEdit { token } => {
                queue.edit_index(&token)?;
                queue.editing = None;
            }
            QueueAction::Withdraw { item } => {
                queue.items.retain(|queued| queued.id != item);
                if queue.editing.as_ref().is_some_and(|edit| edit.id == item) {
                    queue.editing = None;
                }
            }
            QueueAction::Resume => {
                if queue.items.is_empty() || queue.editing.is_some() {
                    return Err(Error::Other(
                        "Finish editing before resuming the queue.".into(),
                    ));
                }
                if !self
                    .live
                    .lock()
                    .get(id)
                    .is_some_and(|live| live.status == Status::Idle)
                {
                    return Err(Error::Other(
                        "The agent must be connected and idle to resume the queue.".into(),
                    ));
                }
                queue.phase = QueuePhase::Waiting;
                self.save_prompt_queue(id, queue).await?;
                if let Some(live) = self.live.lock().get_mut(id) {
                    live.queue_ready = live.status == Status::Idle;
                }
                self.schedule_prompt_queue(id);
                return Ok(());
            }
        }
        self.save_prompt_queue(id, queue).await?;
        self.schedule_prompt_queue(id);
        Ok(())
    }

    pub async fn steer_prompt(self: &Arc<Self>, id: &str, text: &str) -> Result<SteerDelivery> {
        let text = checked_text(text)?;
        self.store().await?;
        self.check_writable(id)?;
        let (done, wait) = oneshot::channel();
        self.send(
            id,
            SessionCmd::Steer {
                text: text.clone(),
                done,
            },
        )?;
        match wait
            .await
            .map_err(|_| Error::Other("The agent stopped before confirming the steer.".into()))?
            .map_err(Error::Other)?
        {
            SteerOutcome::Injected => Ok(SteerDelivery::Steered),
            SteerOutcome::TurnEnded => {
                self.update_prompt_queue(id, QueueAction::Add { text })
                    .await?;
                Ok(SteerDelivery::Queued)
            }
        }
    }

    pub(super) fn disarm_prompt_queue(&self, id: &str) {
        if let Some(live) = self.live.lock().get_mut(id) {
            live.queue_ready = false;
        }
    }

    /// Called while holding the queue lock, so stopping cannot interleave with admission.
    pub(super) async fn pause_prompt_queue(&self, id: &str) -> Result<()> {
        let mut queue = self.prompt_queue(id);
        if queue.items.is_empty() || queue.phase != QueuePhase::Waiting {
            return Ok(());
        }
        queue.phase = QueuePhase::Paused;
        self.save_prompt_queue(id, queue).await
    }

    pub(super) fn schedule_queue_pause(self: &Arc<Self>, id: &str, active: &Arc<AtomicBool>) {
        if self.prompt_queue(id).items.is_empty() {
            return;
        }
        let (sessions, id, active) = (self.clone(), id.to_string(), active.clone());
        tokio::spawn(async move {
            let _guard = sessions.queue_lock.lock().await;
            if active.load(Ordering::Acquire)
                && !sessions
                    .live
                    .lock()
                    .get(&id)
                    .is_some_and(|live| live.queue_ready)
            {
                if let Err(error) = sessions.pause_prompt_queue(&id).await {
                    eprintln!("Couldn't pause pending prompts: {error}");
                }
            }
        });
    }

    pub(super) fn schedule_prompt_queue(self: &Arc<Self>, id: &str) {
        let queue = self.prompt_queue(id);
        if queue.items.is_empty() || queue.phase != QueuePhase::Waiting || queue.editing.is_some() {
            return;
        }
        let (sessions, id) = (self.clone(), id.to_string());
        tokio::spawn(async move {
            if let Err(error) = sessions.dispatch_prompt_queue(&id).await {
                eprintln!("Couldn't send pending prompts: {error}");
            }
        });
    }

    async fn dispatch_prompt_queue(&self, id: &str) -> Result<()> {
        let _guard = self.queue_lock.lock().await;
        self.check_writable(id)?;
        let mut queue = self.prompt_queue(id);
        if queue.items.is_empty() || queue.phase != QueuePhase::Waiting || queue.editing.is_some() {
            return Ok(());
        }
        let ready = || {
            self.live
                .lock()
                .get(id)
                .filter(|live| live.status == Status::Idle && live.queue_ready)
                .map(|live| (live.active.clone(), live.tx.clone()))
        };
        let Some((active, tx)) = ready() else {
            return Ok(());
        };
        let text = queue.batch();
        // Persist the claim before the send. After a crash an unconfirmed
        // batch stays visible and requires a decision before it can be resent.
        queue.phase = QueuePhase::Sending;
        self.save_prompt_queue(id, queue.clone()).await?;
        let (admitted, wait) = oneshot::channel();
        let sent = ready().is_some_and(|(current, _)| Arc::ptr_eq(&active, &current))
            && tx.send(SessionCmd::Prompt { text, admitted }).is_ok();
        let admission = if sent { Some(wait.await) } else { None };
        if matches!(admission, Some(Ok(Ok(())))) {
            if let Err(error) = self.save_prompt_queue(id, PromptQueue::default()).await {
                queue.phase = QueuePhase::Unconfirmed;
                self.publish_prompt_queue(id, queue);
                return Err(error);
            }
        } else {
            queue.phase = if matches!(admission, Some(Err(_))) {
                QueuePhase::Unconfirmed
            } else {
                QueuePhase::Paused
            };
            if let Err(error) = self.save_prompt_queue(id, queue.clone()).await {
                self.publish_prompt_queue(id, queue);
                return Err(error);
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn interrupted_dispatch_recovers_without_replaying() {
        let mut queue = PromptQueue::default();
        queue.add("Run tests".into()).unwrap();
        queue.add("Summarize the result".into()).unwrap();
        queue.phase = QueuePhase::Sending;
        let restored = PromptQueue::recover(&serde_json::to_string(&queue).unwrap()).unwrap();
        assert_eq!(restored.phase, QueuePhase::Unconfirmed);
        assert_eq!(restored.items, queue.items);
        assert_eq!(restored.batch(), "1. Run tests\n\n2. Summarize the result");
    }

    #[test]
    fn queue_limit_does_not_discard_any_messages() {
        let mut queue = PromptQueue::default();
        for index in 0..QUEUE_LIMIT {
            queue.add(format!("Message {index}")).unwrap();
        }
        assert!(queue.add("Overflow".into()).is_err());
        assert_eq!(queue.items.len(), QUEUE_LIMIT);
        assert_eq!(queue.items[0].text, "Message 0");
    }
}
