mod collector;
pub mod datagram;
mod kcp;
mod packet;
mod session;
mod transport;
#[cfg(windows)]
mod windivert;

pub use collector::game_port;
#[cfg(windows)]
pub use collector::run;

#[cfg(not(windows))]
pub fn run(
    _: std::sync::Arc<std::sync::atomic::AtomicBool>,
    _: impl FnMut(crate::Export) -> anyhow::Result<()>,
) -> anyhow::Result<()> {
    anyhow::bail!(
        "Live capture on macOS requires the AP Capture Network Extension; see README.macos.md"
    )
}
