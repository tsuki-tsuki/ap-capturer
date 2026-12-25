//! One isolated UDP flow. The caller enforces OS-level process/endpoint policy.
use super::{collector::Collector, packet, transport::Address};
use crate::Export;
use anyhow::{Result, ensure};
use std::time::Duration;

pub struct DatagramEngine {
    collector: Collector,
}
impl Default for DatagramEngine {
    fn default() -> Self {
        Self::new()
    }
}
impl DatagramEngine {
    pub fn new() -> Self {
        Self {
            collector: Collector::private_session(),
        }
    }
    pub fn push(
        &mut self,
        c2s: bool,
        data: &[u8],
        send: &mut dyn FnMut(bool, &[u8]) -> Result<()>,
    ) -> Result<()> {
        ensure!(data.len() <= 65507, "IPv4 UDP datagram too large");
        self.check_budget()?;
        let raw = envelope(c2s, data);
        let mut forward = |raw: &mut [u8], _: &Address| {
            let packet = packet::parse_ip_udp(raw)
                .ok_or_else(|| anyhow::anyhow!("invalid internal envelope"))?;
            send(packet.is_c2s(), &raw[packet.off..packet.end])
        };
        self.collector
            .on_packet(raw, Address::default(), &mut forward)?;
        self.check_budget()
    }
    pub fn tick(&mut self, send: &mut dyn FnMut(bool, &[u8]) -> Result<()>) -> Result<()> {
        self.collector
            .release_stalled(Duration::from_secs(5), &mut |raw, _| {
                let packet = packet::parse_ip_udp(raw)
                    .ok_or_else(|| anyhow::anyhow!("invalid internal envelope"))?;
                send(packet.is_c2s(), &raw[packet.off..packet.end])
            })?;
        self.check_budget()
    }
    fn check_budget(&self) -> Result<()> {
        ensure!(
            self.collector.buffered_bytes() <= 32 * 1024 * 1024,
            "relay buffer limit exceeded"
        );
        ensure!(
            self.collector.conversation_count() <= 8,
            "relay conversation limit exceeded"
        );
        Ok(())
    }
    pub fn snapshot(&self) -> Export {
        self.collector.snapshot()
    }
    pub fn take_dirty(&mut self) -> bool {
        self.collector.take_dirty()
    }
}

// Never transmitted on the network. Stable addresses/ports give the original
// packet collector the same flow keys throughout a UDP session. Kernel-owned
// sockets handle actual addressing, fragmentation, and checksums on macOS.
fn envelope(c2s: bool, data: &[u8]) -> Vec<u8> {
    let mut raw = vec![0u8; 28 + data.len()];
    raw[0] = 0x45;
    let total = raw.len() as u16;
    raw[2..4].copy_from_slice(&total.to_be_bytes());
    raw[8] = 64;
    raw[9] = 17;
    let (source, destination, sport, dport) = if c2s {
        ([192, 0, 2, 1], [192, 0, 2, 2], 40000u16, packet::GAME_PORT)
    } else {
        ([192, 0, 2, 2], [192, 0, 2, 1], packet::GAME_PORT, 40000u16)
    };
    raw[12..16].copy_from_slice(&source);
    raw[16..20].copy_from_slice(&destination);
    raw[20..22].copy_from_slice(&sport.to_be_bytes());
    raw[22..24].copy_from_slice(&dport.to_be_bytes());
    raw[24..26].copy_from_slice(&((8 + data.len()) as u16).to_be_bytes());
    raw[28..].copy_from_slice(data);
    raw
}

#[cfg(test)]
pub(super) fn test_envelope(c2s: bool, payload: &[u8]) -> Vec<u8> {
    envelope(c2s, payload)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn preserves_both_directions_and_empty_datagrams() {
        let mut engine = DatagramEngine::new();
        for direction in [false, true] {
            for data in [b"not kcp".as_slice(), &[]] {
                let mut sent = Vec::new();
                engine
                    .push(direction, data, &mut |d, p| {
                        sent.push((d, p.to_vec()));
                        Ok(())
                    })
                    .unwrap();
                assert_eq!(sent, vec![(direction, data.to_vec())]);
            }
        }
    }
    #[test]
    fn accepts_largest_ipv4_udp_datagram_and_rejects_oversize() {
        let mut engine = DatagramEngine::new();
        let mut sent = 0;
        engine
            .push(true, &vec![0; 65507], &mut |_, p| {
                sent = p.len();
                Ok(())
            })
            .unwrap();
        assert_eq!(sent, 65507);
        assert!(
            engine
                .push(true, &vec![0; 65508], &mut |_, _| panic!("must not send"))
                .is_err()
        );
    }
    #[test]
    fn propagates_transport_failure() {
        assert!(
            DatagramEngine::new()
                .push(true, b"test", &mut |_, _| anyhow::bail!("socket failed"))
                .is_err()
        );
    }
    #[test]
    fn independent_sessions_have_independent_snapshots() {
        assert_eq!(
            DatagramEngine::new().snapshot(),
            DatagramEngine::new().snapshot()
        );
    }
}
