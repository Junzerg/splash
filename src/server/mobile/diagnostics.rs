//! Ship protocol metadata only. ACP payloads can include credentials, private
//! reasoning, and file contents even inside errors and vendor extensions.
use serde_json::{json, Value};

fn describe(raw: &str) -> Option<Value> {
    let msg: Value = serde_json::from_str(raw).ok()?;
    let obj = msg.as_object()?;
    let kind = match (obj.contains_key("method"), obj.contains_key("id")) {
        (true, true) => "request",
        (true, false) => "notify",
        (false, true) if obj.contains_key("error") => "error",
        (false, true) if obj.contains_key("result") => "result",
        _ => return None,
    };
    let method = match msg["method"].as_str() {
        Some(
            m @ ("initialize"
            | "authenticate"
            | "session/new"
            | "session/load"
            | "session/list"
            | "session/fork"
            | "session/resume"
            | "session/close"
            | "session/prompt"
            | "session/cancel"
            | "session/update"
            | "session/request_permission"
            | "session/set_mode"
            | "session/set_config_option"
            | "session/set_model"
            | "fs/read_text_file"
            | "fs/write_text_file"
            | "terminal/create"
            | "terminal/output"
            | "terminal/release"
            | "terminal/wait_for_exit"
            | "terminal/kill"),
        ) => m,
        Some(_) => "extension",
        None => "",
    };
    let update = if method == "session/update" {
        let u = &msg["params"]["update"];
        if u["kind"] == "think" {
            return None;
        }
        match u["sessionUpdate"].as_str()? {
            t @ ("user_message_chunk"
            | "agent_message_chunk"
            | "tool_call"
            | "tool_call_update"
            | "plan"
            | "available_commands_update"
            | "current_mode_update"
            | "config_option_update"
            | "session_info_update"
            | "usage_update") => Some(t),
            _ => return None,
        }
    } else {
        None
    };
    Some(json!({"method":method, "kind":kind, "update":update,
        "number":msg["id"].as_i64(), "code":msg["error"]["code"].as_i64()}))
}

pub(super) fn page(s: &crate::hub::Sessions, id: &str, cursor: Option<&str>) -> Value {
    let (reset, entries) = s.rpc_since(id, cursor);
    let next = entries.last().map(|(key, _)| key.to_string());
    let rows: Vec<_> = entries
        .iter()
        .filter_map(|(key, entry)| {
            let mut item = describe(&entry.line)?;
            item["id"] = json!(key.to_string());
            item["at"] = json!(entry.at);
            item["dir"] = json!(entry.dir);
            Some(item)
        })
        .collect();
    json!({"rows":rows,"cursor":next.as_deref().or(cursor.filter(|_| !reset)), "reset":reset})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn never_echo_raw_traffic() {
        for raw in [
            r#"{"method":"session/update","params":{"update":{"sessionUpdate":"agent_thought_chunk","content":"private"}}}"#,
            r#"{"method":"session/update","params":{"update":{"sessionUpdate":"tool_call","kind":"think"}}}"#,
            "invalid",
        ] {
            assert!(describe(raw).is_none());
        }
        for raw in [
            r#"{"id":"secret","method":"secret","params":{"token":"secret"}}"#,
            r#"{"id":3,"error":{"message":"secret","code":-32001}}"#,
            r#"{"method":"session/update","params":{"update":{"sessionUpdate":"agent_message_chunk","content":"secret"}}}"#,
        ] {
            assert!(!describe(raw).unwrap().to_string().contains("secret"));
        }
    }
}
