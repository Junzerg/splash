//! A read-only projection of the same mirror that drives live events. Entry
//! indices are always absolute, even when the client skips most of the history.
use super::*;
use crate::acp::model::ToolContent;
use crate::attachments::Attachment;

const PAGE_TURNS: usize = 30;
const INLINE_OUTPUT_BYTES: usize = 4096;

#[derive(Default, Serialize, specta::Type)]
pub struct EarlierHistory {
    pages: Vec<Vec<u32>>,
    turns: u32,
    time: f64,
    ok: u32,
    failed: u32,
    attachments: Vec<Attachment>,
}

#[derive(Serialize, specta::Type)]
pub struct TranscriptPage {
    start: u32,
    entries: Vec<Entry>,
    versions: Vec<u32>,
    deferred: Vec<u32>,
    earlier: EarlierHistory,
}

impl TranscriptPage {
    fn read(snapshot: &TranscriptSnapshot, before: Option<u32>) -> Result<Self> {
        let end = before.map_or(snapshot.entries.len(), |n| n as usize);
        let entries = snapshot
            .entries
            .get(..end)
            .ok_or(Error::NotFound("history has changed"))?;
        // Never split a turn. Include an unfinished tail, including any pending
        // permission, in the first page. A historical page ends on a boundary.
        if before.is_some() && !matches!(entries.last(), Some(Entry::TurnEnd { .. })) {
            return Err(Error::NotFound("history has changed"));
        }
        // Walking backwards keeps a request for an older page proportional
        // to its length. Only the initial response needs the full index.
        let boundaries = entries
            .iter()
            .enumerate()
            .take(end.saturating_sub(1))
            .filter_map(|(i, entry)| matches!(entry, Entry::TurnEnd { .. }).then_some(i + 1));
        let mut start = boundaries.clone().rev().nth(PAGE_TURNS - 1).unwrap_or(0);
        let mut earlier = EarlierHistory::default();
        if before.is_none() && start > 0 {
            if let Some(pending) = entries[..start].iter().position(Entry::is_live) {
                start = boundaries
                    .clone()
                    .take_while(|&i| i <= pending)
                    .last()
                    .unwrap_or(0);
            }
            let keys: Vec<u32> = std::iter::once(0)
                .chain(boundaries)
                .take_while(|&i| i < start)
                .map(|i| i as u32)
                .collect();
            earlier.pages = keys
                .rchunks(PAGE_TURNS)
                .rev()
                .map(<[u32]>::to_vec)
                .collect();
            for entry in &entries[..start] {
                match entry {
                    Entry::TurnEnd { duration_ms, .. } => {
                        earlier.turns += 1;
                        earlier.time += duration_ms;
                    }
                    Entry::Tool { status, .. } if status == "failed" => earlier.failed += 1,
                    Entry::Tool { .. } => earlier.ok += 1,
                    Entry::User { attachments, .. } => {
                        earlier.attachments.extend_from_slice(attachments)
                    }
                    _ => {}
                }
            }
        }
        let mut deferred = Vec::new();
        let page = entries[start..]
            .iter()
            .enumerate()
            .map(|(i, entry)| {
                if let Entry::Tool {
                    id,
                    title,
                    tool_kind,
                    status,
                    locations,
                    content,
                    input,
                    output,
                } = entry
                {
                    let bytes = output.as_ref().map_or(0, String::len)
                        + content
                            .iter()
                            .map(|c| match c {
                                ToolContent::Text { text } => text.len(),
                                _ => 0,
                            })
                            .sum::<usize>();
                    if bytes > INLINE_OUTPUT_BYTES && !entry.is_live() {
                        deferred.push((start + i) as u32);
                        return Entry::Tool {
                            id: id.clone(),
                            title: title.clone(),
                            tool_kind: tool_kind.clone(),
                            status: status.clone(),
                            locations: locations.clone(),
                            input: input.clone(),
                            output: None,
                            content: content
                                .iter()
                                .filter(|c| !matches!(c, ToolContent::Text { .. }))
                                .cloned()
                                .collect(),
                        };
                    }
                }
                entry.clone()
            })
            .collect();
        Ok(Self {
            start: start as u32,
            entries: page,
            versions: snapshot.versions[start..end].to_vec(),
            deferred,
            earlier,
        })
    }
}

impl Sessions {
    pub async fn transcript_page(&self, id: &str, before: Option<u32>) -> Result<TranscriptPage> {
        self.ensure_mirror(id).await?;
        let mirrors = self.mirrors.lock();
        let snapshot = mirrors.get(id).ok_or(Error::NotFound("no such session"))?;
        TranscriptPage::read(snapshot, before)
    }

    pub async fn transcript_tool(
        &self,
        id: &str,
        index: u32,
        tool: &str,
        version: u32,
    ) -> Result<Entry> {
        self.ensure_mirror(id).await?;
        let mirrors = self.mirrors.lock();
        let snapshot = mirrors.get(id).ok_or(Error::NotFound("no such session"))?;
        let i = index as usize;
        match snapshot.entries.get(i) {
            Some(entry @ Entry::Tool { id, .. })
                if id == tool && snapshot.versions.get(i) == Some(&version) =>
            {
                Ok(entry.clone())
            }
            _ => Err(Error::NotFound("tool output has changed")),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn history(n: usize) -> TranscriptSnapshot {
        let mut entries = vec![];
        for i in 0..n {
            entries.push(Entry::User {
                text: i.to_string(),
                attachments: vec![],
            });
            entries.push(Entry::TurnEnd {
                stop_reason: "end_turn".into(),
                duration_ms: 123.,
            });
        }
        TranscriptSnapshot::from_history(entries)
    }

    #[test]
    fn paging_preserves_all_boundaries_and_versions() {
        for n in [0, 1, 30, 31, 60, 61, 300] {
            let mut snap = history(n);
            for (i, version) in snap.versions.iter_mut().enumerate() {
                *version = i as u32 + 1;
            }
            let latest = TranscriptPage::read(&snap, None).unwrap();
            assert_eq!(latest.earlier.turns as usize, n.saturating_sub(PAGE_TURNS));
            assert_eq!(latest.entries.len(), n.min(PAGE_TURNS) * 2);
            let mut before = latest.start;
            for keys in latest.earlier.pages.iter().rev() {
                let page = TranscriptPage::read(&snap, Some(before)).unwrap();
                assert_eq!(page.start, keys[0]);
                let range = page.start as usize..before as usize;
                assert_eq!(page.entries, snap.entries[range.clone()]);
                assert_eq!(page.versions, snap.versions[range]);
                before = page.start;
            }
            assert_eq!(before, 0);
        }
    }

    #[test]
    fn live_questions_stay_in_the_tail_and_invalid_cursors_are_rejected() {
        let mut snap = history(80);
        snap.entries[4] = Entry::Question {
            request_id: "question".into(),
            message: "Ready?".into(),
            schema_json: "{}".into(),
            resolution: None,
        };
        let page = TranscriptPage::read(&snap, None).unwrap();
        assert_eq!(page.start, 4);
        assert!(TranscriptPage::read(&snap, Some(5)).is_err());
        assert!(TranscriptPage::read(&snap, Some(u32::MAX)).is_err());
    }

    #[test]
    fn deferral_omits_only_large_text_and_preserves_the_original() {
        let mut snap = history(31);
        let text = "a".repeat(INLINE_OUTPUT_BYTES + 1);
        snap.entries[2] = Entry::Tool {
            id: "tool".into(),
            title: "Read".into(),
            tool_kind: "read".into(),
            status: "completed".into(),
            input: None,
            output: Some(text.clone()),
            locations: vec![],
            content: vec![
                ToolContent::Text { text },
                ToolContent::Terminal { id: "term".into() },
            ],
        };
        let page = TranscriptPage::read(&snap, None).unwrap();
        assert_eq!(page.deferred, vec![2]);
        assert!(
            matches!(&page.entries[0], Entry::Tool { output: None, content, .. } if content.len() == 1)
        );
        assert!(
            matches!(&snap.entries[2], Entry::Tool { output: Some(_), content, .. } if content.len() == 2)
        );
    }
}
