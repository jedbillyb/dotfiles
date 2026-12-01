//! Android Quick Share receiver for sway with no GUI of its own.
//!
//! rqs_lib (the protocol core of rquickshare) does the networking. When a
//! phone asks to send, this runs `quickshare-confirm`, the same swaynag
//! banner across the top of the screen that AirDrop uses, and answers with
//! its exit code. Files land in QUICKSHARE_DIR (default /mnt/shared/quickshare).
//! Shared text or links are copied to the clipboard instead.

use std::collections::HashMap;
use std::path::PathBuf;
use std::process::Stdio;

use rqs_lib::channel::{ChannelAction, ChannelDirection, ChannelMessage, TransferType};
use rqs_lib::{State, Visibility, RQS};
use tokio::process::Command;
use tokio::sync::broadcast;

fn human(bytes: u64) -> String {
    let b = bytes as f64;
    if b >= 1e9 { format!("{:.1} GB", b / 1e9) }
    else if b >= 1e6 { format!("{:.1} MB", b / 1e6) }
    else if b >= 1e3 { format!("{:.0} kB", b / 1e3) }
    else { format!("{bytes} B") }
}

fn basename(p: &str) -> &str { p.rsplit('/').next().unwrap_or(p) }

async fn notify(summary: &str, body: &str) {
    let _ = Command::new("notify-send").args(["-a", "Quick Share", summary, body])
        .stdout(Stdio::null()).stderr(Stdio::null()).status().await;
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    if std::env::var("RUST_LOG").is_err() {
        std::env::set_var("RUST_LOG", "info,mdns_sd=error,polling=error");
    }
    tracing_subscriber::fmt::init();

    let dir = PathBuf::from(std::env::var("QUICKSHARE_DIR")
        .unwrap_or_else(|_| "/mnt/shared/quickshare".into()));
    std::fs::create_dir_all(&dir)?;
    let confirm = std::env::var("QUICKSHARE_CONFIRM")
        .unwrap_or_else(|_| "quickshare-confirm".into());

    let mut rqs = RQS::new(Visibility::Visible, None, Some(dir.clone()));
    let mut rx = rqs.message_sender.subscribe();
    let tx = rqs.message_sender.clone();
    rqs.run().await?;

    // id -> pid of the banner still waiting for an answer, so a phone that
    // cancels takes the banner down with it.
    let mut banners: HashMap<String, u32> = HashMap::new();
    let (done_tx, mut done_rx) = tokio::sync::mpsc::unbounded_channel::<String>();

    loop {
        tokio::select! {
            _ = tokio::signal::ctrl_c() => break,
            Some(id) = done_rx.recv() => { banners.remove(&id); }
            msg = rx.recv() => {
                let msg = match msg {
                    Ok(m) => m,
                    Err(broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(_) => break,
                };
                if msg.direction != ChannelDirection::LibToFront
                    || msg.rtype != Some(TransferType::Inbound) { continue; }
                let meta = msg.meta.clone().unwrap_or_default();
                let sender = meta.source.as_ref().map(|s| s.name.clone())
                    .unwrap_or_else(|| "A phone".into());
                match msg.state {
                    Some(State::WaitingForUserConsent) if !banners.contains_key(&msg.id) => {
                        let what = match (&meta.files, &meta.text_description) {
                            (Some(f), _) if f.len() == 1 => format!("{} ({})", basename(&f[0]), human(meta.total_bytes)),
                            (Some(f), _) if !f.is_empty() => format!("{} files ({})", f.len(), human(meta.total_bytes)),
                            (_, Some(t)) => t.clone(),
                            _ => "something".into(),
                        };
                        let pin = meta.pin_code.clone().unwrap_or_default();
                        let child = Command::new(&confirm).args([&sender, &what, &pin])
                            .stdout(Stdio::null()).spawn();
                        let mut child = match child {
                            Ok(c) => c,
                            Err(e) => {
                                eprintln!("cannot run {confirm}: {e} - rejecting");
                                let _ = tx.send(answer(&msg.id, ChannelAction::RejectTransfer));
                                continue;
                            }
                        };
                        if let Some(pid) = child.id() { banners.insert(msg.id.clone(), pid); }
                        let (tx, id, done) = (tx.clone(), msg.id.clone(), done_tx.clone());
                        tokio::spawn(async move {
                            let ok = child.wait().await.map(|s| s.success()).unwrap_or(false);
                            let act = if ok { ChannelAction::AcceptTransfer } else { ChannelAction::RejectTransfer };
                            let _ = tx.send(answer(&id, act));
                            let _ = done.send(id);
                        });
                    }
                    Some(State::Cancelled) | Some(State::Disconnected) | Some(State::Rejected) => {
                        if let Some(pid) = banners.remove(&msg.id) {
                            let _ = Command::new("kill").arg(pid.to_string()).status().await;
                        }
                    }
                    Some(State::Finished) => {
                        if let Some(text) = meta.text_payload.clone() {
                            if let Ok(mut c) = Command::new("wl-copy").stdin(Stdio::piped()).spawn() {
                                use tokio::io::AsyncWriteExt;
                                if let Some(mut si) = c.stdin.take() { let _ = si.write_all(text.as_bytes()).await; }
                                let _ = c.wait().await;
                            }
                            notify(&format!("Copied from {sender}"), &text).await;
                        } else if let Some(f) = &meta.files {
                            let names: Vec<&str> = f.iter().map(|s| basename(s)).collect();
                            notify(&format!("Received from {sender}"),
                                   &format!("{} → {}", names.join(", "), dir.display())).await;
                        }
                    }
                    _ => {}
                }
            }
        }
    }
    rqs.stop().await;
    Ok(())
}

fn answer(id: &str, action: ChannelAction) -> ChannelMessage {
    ChannelMessage {
        id: id.to_string(),
        direction: ChannelDirection::FrontToLib,
        action: Some(action),
        ..Default::default()
    }
}
