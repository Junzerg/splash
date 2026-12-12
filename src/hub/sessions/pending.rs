use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use tokio::sync::oneshot;

use super::{Error, Result, Sessions};
use crate::acp::actor::{SessionCmd, Status, SteerOutcome};
use crate::attachments::{self, Attachment, AttachmentFile};
use crate::store;

const QUEUE_LIMIT: usize = 10;
pub(super) const SLASH_WHILE_BUSY: &str =
    "Slash commands can be sent once the current turn finishes.";

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, specta::Type)]
pub struct QueuedPrompt {
    pub id: String,
    pub text: String,
    #[serde(default)]
    pub attachments: Vec<Attachment>,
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
    #[serde(default)]
    pub steering: Option<String>,
}

impl PromptQueue {
    pub(super) fn recover(json: &str) -> Result<Self> {
        let mut queue: Self =
            serde_json::from_str(json).map_err(|error| Error::Store(error.to_string()))?;
        queue.phase = match (queue.phase, queue.steering.take()) {
            (QueuePhase::Sending | QueuePhase::Unconfirmed, _) | (_, Some(_)) => {
                QueuePhase::Unconfirmed
            }
            _ => QueuePhase::Paused,
        };
        queue.editing = None;
        Ok(queue)
    }

    #[cfg(test)]
    fn batch(&self) -> String {
        Self::batch_text(&self.items)
    }

    fn batch_text(items: &[QueuedPrompt]) -> String {
        if let [item] = items {
            return item.text.clone();
        }
        items
            .iter()
            .enumerate()
            .map(|(index, item)| format!("{}. {}", index + 1, item.text))
            .collect::<Vec<_>>()
            .join("\n\n")
    }

    fn add(&mut self, text: String, attachments: Vec<Attachment>) -> Result<()> {
        if self.items.len() >= QUEUE_LIMIT {
            return Err(Error::Other(
                "This session already has 10 queued messages.".into(),
            ));
        }
        self.items.push(QueuedPrompt {
            id: store::new_id("prompt"),
            text,
            attachments,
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
    Add {
        text: String,
    },
    Edit {
        item: String,
    },
    Save {
        token: String,
        text: String,
        #[serde(default)]
        remove_attachments: Vec<String>,
    },
    CancelEdit {
        token: String,
    },
    Withdraw {
        item: String,
    },
    Steer {
        item: String,
    },
    Resume,
}

#[derive(Clone, Copy, Serialize, specta::Type)]
#[serde(rename_all = "snake_case")]
pub enum SteerDelivery {
    Steered,
    Queued,
}

fn checked_text(text: &str) -> Result<String> {
    checked_message(text, false)
}

fn checked_message(text: &str, has_files: bool) -> Result<String> {
    let text = text.trim();
    if text.starts_with('/') {
        return Err(Error::Other(SLASH_WHILE_BUSY.into()));
    }
    if text.is_empty() && !has_files {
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

    pub(super) fn check_writable(&self, id: &str) -> Result<()> {
        let record = self.record(id)?;
        if record.archived || record.source.deleted {
            return Err(Error::Other("Archived sessions are read-only.".into()));
        }
        Ok(())
    }

    async fn save_prompt_queue(&self, id: &str, queue: PromptQueue) -> Result<()> {
        self.write_prompt_queue(id, queue, &[], &[]).await
    }

    async fn write_prompt_queue(
        &self,
        id: &str,
        queue: PromptQueue,
        files: &[AttachmentFile],
        removed: &[String],
    ) -> Result<()> {
        let json = (!queue.items.is_empty())
            .then(|| serde_json::to_string(&queue))
            .transpose()
            .map_err(|error| Error::Store(error.to_string()))?;
        self.store()
            .await?
            .write_pending(id, json.as_deref(), files, removed)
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

    pub(crate) async fn move_prompt_up(self: &Arc<Self>, id: &str, item: &str) -> Result<()> {
        let _guard = self.queue_lock.lock().await;
        self.store().await?;
        self.check_writable(id)?;
        let mut queue = self.prompt_queue(id);
        if queue.editing.is_some()
            || queue.steering.is_some()
            || !matches!(queue.phase, QueuePhase::Waiting | QueuePhase::Paused)
        {
            return Err(Error::Other(
                "Queue is busy or delivery is unconfirmed".into(),
            ));
        }
        let index = queue
            .items
            .iter()
            .position(|q| q.id == item)
            .filter(|i| *i > 0)
            .ok_or(Error::NotFound("Message cannot move up"))?;
        queue.items.swap(index, index - 1);
        self.save_prompt_queue(id, queue).await?;
        self.schedule_prompt_queue(id);
        Ok(())
    }

    pub async fn update_prompt_queue(
        self: &Arc<Self>,
        id: &str,
        action: QueueAction,
    ) -> Result<()> {
        self.update_queue(id, action, Vec::new()).await
    }

    pub async fn queue_with_files(
        self: &Arc<Self>,
        id: &str,
        text: String,
        files: Vec<AttachmentFile>,
    ) -> Result<()> {
        attachments::check_message(&files)?;
        self.update_queue(id, QueueAction::Add { text }, files)
            .await
    }

    async fn update_queue(
        self: &Arc<Self>,
        id: &str,
        action: QueueAction,
        files: Vec<AttachmentFile>,
    ) -> Result<()> {
        if let QueueAction::Steer { item } = action {
            let sessions = self.clone();
            let id = id.to_string();
            // Keep the claim and its settlement together even if the browser disconnects.
            return tokio::spawn(async move { sessions.steer_queued_prompt(&id, &item).await })
                .await
                .map_err(|error| Error::Other(error.to_string()))?;
        }
        let _guard = self.queue_lock.lock().await;
        self.store().await?;
        self.check_writable(id)?;
        let mut queue = self.prompt_queue(id);
        if queue.phase == QueuePhase::Sending
            || (queue.steering.is_some() && !matches!(action, QueueAction::Add { .. }))
        {
            return Err(Error::Other("These queued messages are being sent.".into()));
        }
        let mut removed = Vec::new();
        match action {
            QueueAction::Add { text } => {
                queue.add(
                    checked_message(&text, !files.is_empty())?,
                    files.iter().map(|file| file.info.clone()).collect(),
                )?;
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
            QueueAction::Save {
                token,
                text,
                remove_attachments,
            } => {
                let index = queue.edit_index(&token)?;
                let item = &mut queue.items[index];
                item.attachments.retain(|file| {
                    let remove = remove_attachments.contains(&file.id);
                    if remove {
                        removed.push(file.id.clone());
                    }
                    !remove
                });
                item.text = checked_message(&text, !item.attachments.is_empty())?;
                queue.editing = None;
            }
            QueueAction::CancelEdit { token } => {
                queue.edit_index(&token)?;
                queue.editing = None;
            }
            QueueAction::Withdraw { item } => {
                // Dispatch may have claimed the batch while a client was still
                // displaying it. Never acknowledge withdrawal after dispatch.
                let index = queue
                    .items
                    .iter()
                    .position(|queued| queued.id == item)
                    .ok_or(Error::NotFound(
                        "This message is no longer queued. Check the conversation before retrying.",
                    ))?;
                let withdrawn = queue.items.remove(index);
                removed.extend(withdrawn.attachments.into_iter().map(|file| file.id));
                if queue.editing.as_ref().is_some_and(|edit| edit.id == item) {
                    queue.editing = None;
                }
            }
            QueueAction::Steer { .. } => unreachable!("steering has its own transaction"),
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
        self.write_prompt_queue(id, queue, &files, &removed).await?;
        self.schedule_prompt_queue(id);
        Ok(())
    }

    fn request_steer(
        &self,
        id: &str,
        text: String,
    ) -> Result<oneshot::Receiver<std::result::Result<SteerOutcome, String>>> {
        let (done, wait) = oneshot::channel();
        self.send(id, SessionCmd::Steer { text, done })?;
        Ok(wait)
    }

    pub async fn steer_prompt(self: &Arc<Self>, id: &str, text: &str) -> Result<SteerDelivery> {
        let text = checked_text(text)?;
        self.store().await?;
        self.check_writable(id)?;
        match self
            .request_steer(id, text.clone())?
            .await
            .map_err(|_| {
                Error::Unconfirmed("The agent stopped before confirming the steer.".into())
            })?
            .map_err(Error::Unconfirmed)?
        {
            SteerOutcome::Injected => Ok(SteerDelivery::Steered),
            SteerOutcome::Rejected(message) => Err(Error::Other(message)),
            SteerOutcome::TurnEnded => {
                self.update_prompt_queue(id, QueueAction::Add { text })
                    .await?;
                Ok(SteerDelivery::Queued)
            }
        }
    }

    async fn steer_queued_prompt(self: &Arc<Self>, id: &str, item: &str) -> Result<()> {
        let requested = {
            let _guard = self.queue_lock.lock().await;
            self.store().await?;
            self.check_writable(id)?;
            let mut queue = self.prompt_queue(id);
            if matches!(queue.phase, QueuePhase::Sending | QueuePhase::Unconfirmed)
                || queue.steering.is_some()
                || queue.editing.is_some()
            {
                return Err(Error::Other("The queue is not ready to steer.".into()));
            }
            let queued = queue
                .items
                .iter()
                .find(|queued| queued.id == item)
                .ok_or(Error::NotFound("This queued message is no longer waiting."))?;
            if !queued.attachments.is_empty() {
                return Err(Error::Other(
                    "Messages with attachments are sent as their own turn.".into(),
                ));
            }
            let text = queued.text.clone();
            queue.steering = Some(item.into());
            self.save_prompt_queue(id, queue).await?;
            self.request_steer(id, text)
        };

        let delivery = match requested {
            Ok(wait) => {
                match tokio::time::timeout(std::time::Duration::from_secs(20), wait).await {
                    Ok(Ok(delivery)) => delivery,
                    _ => Err("The agent did not confirm the steer.".into()),
                }
            }
            Err(error) => Ok(SteerOutcome::Rejected(error.to_string())),
        };
        let _guard = self.queue_lock.lock().await;
        let mut queue = self.prompt_queue(id);
        if queue.steering.as_deref() != Some(item) {
            return Ok(());
        }
        queue.steering = None;
        let mut unconfirmed = queue.clone();
        unconfirmed.phase = QueuePhase::Unconfirmed;
        let result = match delivery {
            Ok(SteerOutcome::Injected) => {
                queue.items.retain(|queued| queued.id != item);
                Ok(())
            }
            Ok(SteerOutcome::TurnEnded) => Ok(()),
            Ok(SteerOutcome::Rejected(message)) => Err(Error::Other(message)),
            Err(message) => {
                queue.phase = QueuePhase::Unconfirmed;
                Err(Error::Other(message))
            }
        };
        if let Err(error) = self.save_prompt_queue(id, queue).await {
            self.publish_prompt_queue(id, unconfirmed);
            return Err(error);
        }
        self.schedule_prompt_queue(id);
        result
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
        if queue.items.is_empty()
            || queue.phase != QueuePhase::Waiting
            || queue.editing.is_some()
            || queue.steering.is_some()
        {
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
        if queue.items.is_empty()
            || queue.phase != QueuePhase::Waiting
            || queue.editing.is_some()
            || queue.steering.is_some()
        {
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
        // Preserve text-only batching. An attachment message gets its own
        // turn so the original message limits and file associations hold.
        let count = queue
            .items
            .iter()
            .take_while(|item| item.attachments.is_empty())
            .count()
            .max(1);
        let batch = &queue.items[..count];
        let text = PromptQueue::batch_text(batch);
        let store = self.store().await?;
        let mut files = Vec::new();
        for file in batch.iter().flat_map(|item| &item.attachments) {
            files.push(store.attachment(id, &file.id).await?);
        }
        let files = Some(self.prompt_files(id, store, files));
        // Persist the claim before the send. After a crash an unconfirmed
        // batch stays visible and requires a decision before it can be resent.
        queue.phase = QueuePhase::Sending;
        self.save_prompt_queue(id, queue.clone()).await?;
        let (admitted, wait) = oneshot::channel();
        let sent = ready().is_some_and(|(current, _)| Arc::ptr_eq(&active, &current))
            && tx
                .send(SessionCmd::Prompt {
                    text,
                    admitted,
                    files,
                })
                .is_ok();
        let admission = if sent { Some(wait.await) } else { None };
        if matches!(admission, Some(Ok(Ok(())))) {
            let mut remaining = queue.clone();
            remaining.items.drain(..count);
            remaining.phase = QueuePhase::Waiting;
            if let Err(error) = self.save_prompt_queue(id, remaining).await {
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
        queue.add("Run tests".into(), Vec::new()).unwrap();
        queue
            .add("Summarize the result".into(), Vec::new())
            .unwrap();
        queue.phase = QueuePhase::Sending;
        let restored = PromptQueue::recover(&serde_json::to_string(&queue).unwrap()).unwrap();
        assert_eq!(restored.phase, QueuePhase::Unconfirmed);
        assert_eq!(restored.items, queue.items);
        assert_eq!(restored.batch(), "1. Run tests\n\n2. Summarize the result");
    }

    #[test]
    fn interrupted_steer_recovers_without_replaying() {
        let mut queue = PromptQueue::default();
        queue.add("Explain the error".into(), Vec::new()).unwrap();
        queue.steering = Some(queue.items[0].id.clone());

        let restored = PromptQueue::recover(&serde_json::to_string(&queue).unwrap()).unwrap();
        assert_eq!(restored.phase, QueuePhase::Unconfirmed);
        assert_eq!(restored.items, queue.items);
        assert_eq!(restored.steering, None);
    }

    #[test]
    fn queue_limit_does_not_discard_any_messages() {
        let mut queue = PromptQueue::default();
        for index in 0..QUEUE_LIMIT {
            queue.add(format!("Message {index}"), Vec::new()).unwrap();
        }
        assert!(queue.add("Overflow".into(), Vec::new()).is_err());
        assert_eq!(queue.items.len(), QUEUE_LIMIT);
        assert_eq!(queue.items[0].text, "Message 0");
    }
}
