// Opaque Windows packet metadata; unused by datagram transports.
#[repr(C, align(8))]
#[derive(Clone, Copy)]
pub struct Address(pub [u8; 80]);
impl Default for Address {
    fn default() -> Self {
        Self([0; 80])
    }
}
