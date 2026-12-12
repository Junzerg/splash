//! Goal snapshots and controls in the v1 JetBrains AIR metadata namespace.
use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "lowercase")]
pub enum GoalAction {
    Set,
    Pause,
    Resume,
    Clear,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "lowercase")]
pub enum GoalStatus {
    Active,
    Paused,
    Blocked,
    Limited,
    Complete,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct Goal {
    pub objective: String,
    pub status: GoalStatus,
    pub time_used_seconds: Option<u32>,
    pub tokens_used: Option<u32>,
    pub token_budget: Option<u32>,
    pub iterations: Option<u32>,
    pub last_reason: Option<String>,
}

pub fn actions(meta: Option<&serde_json::Map<String, Value>>) -> Vec<GoalAction> {
    let Some(air) = meta.and_then(|m| m.get("jetbrains")).map(|j| &j["air"]) else {
        return vec![];
    };
    let goal = &air["goal"];
    if air["version"] != 1 || goal["version"] != 1 || goal["controlMethod"] != "_session/goal" {
        return vec![];
    }
    goal["actions"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|a| serde_json::from_value(a.clone()).ok())
        .collect()
}

/// A missing or malformed patch leaves the previous goal intact. Only null clears it.
pub fn apply(meta: &Value, current: &mut Option<Goal>) -> bool {
    let air = &meta["jetbrains"]["air"];
    if air["version"] != 1 {
        return false;
    }
    let Some(value) = air.get("goal") else {
        return false;
    };
    let Ok(next) = serde_json::from_value(value.clone()) else {
        return false;
    };
    *current = next;
    true
}

/// Check the displayed goal inside the session actor. Usage counters may
/// advance while an editor is open without invalidating the user's edit.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct GoalCondition {
    pub goal: Option<Goal>,
}

impl GoalCondition {
    pub fn permits(&self, current: Option<&Goal>, action: GoalAction) -> bool {
        match (&self.goal, current) {
            (None, None) => action == GoalAction::Set,
            (Some(old), Some(now))
                if old.objective == now.objective && old.status == now.status =>
            {
                match action {
                    GoalAction::Set | GoalAction::Clear => true,
                    GoalAction::Pause => now.status == GoalStatus::Active,
                    GoalAction::Resume => {
                        matches!(now.status, GoalStatus::Paused | GoalStatus::Blocked)
                    }
                }
            }
            _ => false,
        }
    }
}

pub struct PendingGoal {
    action: GoalAction,
    objective: Option<String>,
    pub done: tokio::sync::oneshot::Sender<Result<(), String>>,
    result: tokio::sync::oneshot::Receiver<Result<(), String>>,
    deadline: tokio::time::Instant,
}

impl PendingGoal {
    pub fn start(
        cx: &agent_client_protocol::ConnectionTo<agent_client_protocol::Agent>,
        session: &agent_client_protocol::schema::v1::SessionId,
        action: GoalAction,
        objective: Option<String>,
        done: tokio::sync::oneshot::Sender<Result<(), String>>,
    ) -> Option<Self> {
        let mut params = serde_json::json!({"sessionId": session, "action": action});
        if action == GoalAction::Set {
            let text = objective.as_deref().unwrap_or_default().trim();
            // Claude translates set into a slash command, where "clear" deletes the goal.
            if text.is_empty() || text.chars().count() > 4000 || text == "clear" {
                let _ = done.send(Err(
                    "Enter a goal of 1–4000 characters other than ‘clear’.".into()
                ));
                return None;
            }
            params["objective"] = Value::String(text.to_owned());
        }
        let (tx, result) = tokio::sync::oneshot::channel();
        // A resume or edit may start a whole turn. Keep consuming its eventual
        // response even if a matching snapshot has already confirmed the change.
        let sent = agent_client_protocol::UntypedMessage::new("_session/goal", params).and_then(
            |request| {
                cx.send_request(request)
                    .on_receiving_result(move |response| async move {
                        let _ = tx.send(response.map(|_| ()).map_err(|error| error.to_string()));
                        Ok(())
                    })
            },
        );
        if let Err(error) = sent {
            let _ = done.send(Err(error.to_string()));
            return None;
        }
        Some(Self {
            action,
            objective,
            done,
            result,
            deadline: tokio::time::Instant::now() + std::time::Duration::from_secs(30),
        })
    }

    pub async fn response(&mut self) -> Result<(), String> {
        tokio::time::timeout_at(self.deadline, &mut self.result)
            .await
            .map_err(|_| "The agent did not confirm the goal change.".to_string())?
            .map_err(|_| "The agent disconnected.".to_string())?
    }

    pub fn confirmed(&self, goal: Option<&Goal>) -> bool {
        match (self.action, goal) {
            (GoalAction::Clear, None) => true,
            (GoalAction::Set, Some(g)) => {
                Some(g.objective.as_str()) == self.objective.as_deref().map(str::trim)
            }
            (GoalAction::Pause, Some(g)) => g.status == GoalStatus::Paused,
            (GoalAction::Resume, Some(g)) => g.status == GoalStatus::Active,
            _ => false,
        }
    }
}

use std::time::{Duration, Instant};

/// The live actor outlasts browser reloads and tab switches. Keep this estimate
/// separate from the agent's usage so the original report stays inspectable.
#[derive(Default)]
pub(crate) struct Clock {
    objective: Option<String>,
    accrued: Duration,
    since: Option<Instant>,
}

impl Clock {
    pub fn elapsed(&self, now: Instant) -> Duration {
        self.accrued
            + self
                .since
                .map_or(Duration::ZERO, |start| now.saturating_duration_since(start))
    }

    pub fn observe(&mut self, goal: Option<&Goal>, running: bool, now: Instant) {
        let Some(goal) = goal else {
            *self = Self::default();
            return;
        };
        let reported = Duration::from_secs(goal.time_used_seconds.unwrap_or_default().into());
        self.accrued = if self.objective.as_ref() == Some(&goal.objective) {
            self.elapsed(now).max(reported)
        } else {
            self.objective = Some(goal.objective.clone());
            reported
        };
        self.since = (running && goal.status == GoalStatus::Active).then_some(now);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn clock_counts_only_active_intervals() {
        let mut goal: Goal =
            serde_json::from_value(json!({"objective":"audit","status":"active"})).unwrap();
        let mut clock = Clock::default();
        let start = Instant::now();
        let at = |s| start + Duration::from_secs(s);
        clock.observe(Some(&goal), true, start);
        goal.status = GoalStatus::Paused;
        clock.observe(Some(&goal), true, at(11));
        assert_eq!(clock.elapsed(at(21)).as_secs(), 11);
        goal.status = GoalStatus::Active;
        clock.observe(Some(&goal), true, at(21));
        clock.observe(Some(&goal), false, at(25));
        assert_eq!(clock.elapsed(at(100)).as_secs(), 15);
        clock.observe(None, false, at(101));
        clock.observe(Some(&goal), true, at(102));
        assert_eq!(clock.elapsed(at(102)), Duration::ZERO);
    }

    #[test]
    fn only_explicit_null_removes_a_goal() {
        let mut transcript = super::super::map::Transcript::new();
        let update = |goal: Value| {
            json!({"sessionUpdate":"session_info_update","_meta":{
                "jetbrains":{"air":{"version":1,"goal":goal}}
            }})
        };
        for status in ["active", "paused", "limited", "blocked", "complete"] {
            let effects = transcript.apply(&update(
                json!({"objective":"Test","status":status,"timeUsedSeconds":68}),
            ));
            assert!(effects.meta_changed);
            let goal = transcript.meta.goal.as_ref().unwrap();
            assert_eq!(json!(goal.status), status);
            assert_eq!(goal.time_used_seconds, Some(68));
        }
        assert_eq!(transcript.meta.info_revision, 0);
        transcript.apply(&json!({"sessionUpdate":"session_info_update","title":"Keep this"}));
        transcript.apply(&update(json!({"status":"unknown"})));
        assert_eq!(
            transcript.meta.goal.as_ref().unwrap().status,
            GoalStatus::Complete
        );
        transcript.apply(&update(Value::Null));
        assert!(transcript.meta.goal.is_none());
        assert_eq!(transcript.meta.title.as_deref(), Some("Keep this"));
    }
}
