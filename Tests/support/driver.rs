//! Local test driver for the synthetic player, connected to the spawning test's
//! standard streams only. No debugging port or external browser is needed.
use crate::{Event, Proxy, links, views::Views};
use serde::Deserialize;
use serde_json::{Value, json};
use std::io::{self, BufRead};
use webview2_com::CallDevToolsProtocolMethodCompletedHandler;
use windows::core::HSTRING;
use wry::WebViewExtWindows;

#[derive(Debug, Deserialize)]
pub struct Command {
    id: u32,
    view: String,
    method: String,
    params: Value,
}

pub fn start(proxy: Proxy) -> io::Result<()> {
    std::thread::Builder::new()
        .name("fixture-driver".into())
        .spawn(move || {
            println!("{}", json!({"ready":true}));
            for line in io::stdin().lock().lines().map_while(Result::ok) {
                let Ok(cmd) = serde_json::from_str(&line) else {
                    break;
                };
                if proxy.send_event(Event::Test(cmd)).is_err() {
                    return;
                }
            }
            let _ = proxy.send_event(Event::Menu("quit".into()));
        })?;
    Ok(())
}

impl Command {
    pub fn run(self, views: &Views) {
        let Self {
            id,
            view,
            method,
            params,
        } = self;
        let Some(origin) = &views.fixture else { return };
        let target = match view.as_str() {
            "shell" => Some(&views.shell),
            "panel" => views.panel.as_ref(),
            "site"
                if views
                    .site
                    .url()
                    .ok()
                    .and_then(|s| links::web_url(&s))
                    .is_some_and(|url| url.origin().ascii_serialization() == *origin) =>
            {
                Some(&views.site)
            }
            _ => None,
        };
        let Some(target) = target else {
            println!("{}", json!({"id":id,"pending":true}));
            return;
        };
        if !matches!(
            method.as_str(),
            "Runtime.evaluate" | "Input.dispatchMouseEvent" | "Page.captureScreenshot"
        ) {
            println!("{}", json!({"id":id,"error":"Unknown test command"}));
            return;
        }
        let callback = CallDevToolsProtocolMethodCompletedHandler::create(Box::new(
            move |status, response| {
                let message = match status.map_err(|e| e.to_string()).and_then(|()| {
                    serde_json::from_str::<Value>(&response).map_err(|e| e.to_string())
                }) {
                    Ok(value) => json!({"id":id,"result":value}),
                    Err(e) => json!({"id":id,"error":e}),
                };
                println!("{message}");
                Ok(())
            },
        ));
        // SAFETY: The controller is owned by this UI thread, and the callback
        // captures only a numeric request id. WebView2 holds its COM reference.
        if let Err(e) = unsafe {
            target.webview().CallDevToolsProtocolMethod(
                &HSTRING::from(method),
                &HSTRING::from(params.to_string()),
                &callback,
            )
        } {
            println!("{}", json!({"id":id,"error":e.to_string()}));
        }
    }
}
