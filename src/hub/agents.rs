//! The agent list: what's installed, the last probe of each, and the extra
//! arguments the user gave them.

use std::collections::HashMap;
use std::sync::Arc;

use parking_lot::Mutex;

use super::{split_args, warm_env, Core, Error, Result};
use crate::agents::detect::{self, AgentStatus};
use crate::agents::probe;
use crate::agents::updates::{self, AgentUpgrade, InstallMethod};

pub struct Agents {
    core: Arc<Core>,
    /// Detection is slow (it runs every CLI); keep the last result.
    cache: Mutex<Vec<AgentStatus>>,
    operations: tokio::sync::RwLock<()>,
}

impl Agents {
    pub fn new(core: Arc<Core>) -> Self {
        Self {
            core,
            cache: Mutex::default(),
            operations: tokio::sync::RwLock::default(),
        }
    }

    pub async fn list(&self, refresh: bool) -> Result<Vec<AgentStatus>> {
        if !refresh {
            let cached = self.cache.lock();
            if !cached.is_empty() {
                return Ok(cached.clone());
            }
        }
        let _operation = self.operations.read().await;
        let store = self.core.store().await?;
        warm_env().await;
        let mut list = detect::detect_all().await;
        let probes: HashMap<String, String> = store.probes().await?.into_iter().collect();
        for a in &mut list {
            a.probe = probes.get(&a.id).and_then(|j| serde_json::from_str(j).ok());
            a.extra_args = store.extra_args(&a.id).await.unwrap_or_default();
        }
        *self.cache.lock() = list.clone();
        Ok(list)
    }

    pub async fn probe(&self, agent_id: &str) -> Result<AgentStatus> {
        let _operation = self.operations.read().await;
        let spec = self.core.agent(agent_id)?;
        let store = self.core.store().await?;
        warm_env().await;
        let raw_args = store.extra_args(agent_id).await?;
        let extra = split_args(&raw_args)?;
        let result = probe::probe(spec, &extra).await;
        store
            .save_probe(
                agent_id,
                &serde_json::to_string(&result).unwrap_or_default(),
            )
            .await?;
        let mut status = detect::detect(spec).await;
        status.probe = Some(result);
        // This string names an agent profile for history imports. Keep the
        // user's exact quoting rather than reconstructing a different profile
        // from argv.
        status.extra_args = raw_args;
        self.replace(status.clone());
        Ok(status)
    }

    pub async fn upgrade(
        &self,
        agent_id: &str,
        method: InstallMethod,
        expected_version: &str,
    ) -> Result<AgentUpgrade> {
        let _operation = self.operations.write().await;
        let spec = self.core.agent(agent_id)?;
        let store = self.core.store().await?;
        warm_env().await;
        let before = detect::detect(spec).await;
        let result = if before.version.as_deref() == Some(expected_version) {
            updates::upgrade(&before, method).await
        } else {
            Err(
                "The installed version changed. Review the refreshed version before updating."
                    .into(),
            )
        };
        let mut agent = detect::detect(spec).await;
        agent.extra_args = store.extra_args(agent_id).await?;
        let changed = agent.installed && agent.version.is_some() && agent.version != before.version;
        if agent.version.as_deref() == Some(expected_version) && agent.installed {
            agent.probe = store
                .probes()
                .await?
                .iter()
                .find(|(id, _)| id == agent_id)
                .and_then(|(_, data)| serde_json::from_str(data).ok());
        } else {
            // The old handshake described a different executable version.
            store.clear_probe(agent_id).await?;
        }
        self.replace(agent.clone());
        let update = updates::check(std::slice::from_ref(&agent), Some(agent_id))
            .await
            .pop();
        let (failed, message) = match result {
            Err(error) => (true, Some(error.to_string())),
            Ok(()) if !agent.installed || agent.version.is_none() => (
                true,
                Some("Couldn't verify the CLI version after updating. Check the installation and refresh.".into()),
            ),
            Ok(()) if !changed => (false, Some("The updater kept the installed version.".into())),
            Ok(()) => (false, None),
        };
        Ok(AgentUpgrade {
            agent,
            update,
            failed,
            message,
        })
    }

    pub async fn set_args(&self, agent_id: &str, args: &str) -> Result<AgentStatus> {
        let args = args.trim();
        split_args(args)?;
        self.list(false).await?;
        let _operation = self.operations.read().await;
        self.core
            .store()
            .await?
            .set_extra_args(agent_id, args)
            .await?;
        let mut status = self
            .cache
            .lock()
            .iter()
            .find(|a| a.id == agent_id)
            .cloned()
            .ok_or(Error::NotFound("unknown agent"))?;
        status.extra_args = args.to_string();
        self.replace(status.clone());
        Ok(status)
    }

    fn replace(&self, status: AgentStatus) {
        {
            let mut cache = self.cache.lock();
            match cache.iter_mut().find(|a| a.id == status.id) {
                Some(a) => *a = status.clone(),
                None => cache.push(status.clone()),
            }
        }
        self.core.emit("agents", &status);
    }
}
