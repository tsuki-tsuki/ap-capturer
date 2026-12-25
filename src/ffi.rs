//! C ABI used only inside the signed macOS extension. No disk I/O or payload logs.
use crate::listener::datagram::DatagramEngine;
use std::{
    ffi::c_void,
    panic::{AssertUnwindSafe, catch_unwind},
    ptr, slice,
};

pub struct ApEngine(DatagramEngine);
pub type ApSend = unsafe extern "C" fn(*mut c_void, u8, *const u8, usize) -> i32;
#[repr(C)]
pub struct ApBuffer {
    pub data: *mut u8,
    pub length: usize,
}
impl ApBuffer {
    fn empty() -> Self {
        Self {
            data: ptr::null_mut(),
            length: 0,
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn ap_engine_new() -> *mut ApEngine {
    catch_unwind(|| Box::into_raw(Box::new(ApEngine(DatagramEngine::new()))))
        .unwrap_or(ptr::null_mut())
}

/// # Safety
/// `engine` must be null or an owned context from ap_engine_new, freed once, with no calls in flight.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ap_engine_free(engine: *mut ApEngine) {
    if !engine.is_null() {
        drop(unsafe { Box::from_raw(engine) });
    }
}

/// # Safety
/// Context is exclusively borrowed, data is valid for length bytes, callback obeys the header contract.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ap_engine_push(
    engine: *mut ApEngine,
    c2s: u8,
    data: *const u8,
    length: usize,
    send: Option<ApSend>,
    user: *mut c_void,
) -> i32 {
    if engine.is_null()
        || c2s > 1
        || length > 65507
        || (data.is_null() && length != 0)
        || send.is_none()
    {
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let bytes = if length == 0 {
            &[]
        } else {
            unsafe { slice::from_raw_parts(data, length) }
        };
        let send = send.unwrap();
        let result = unsafe { &mut *engine }
            .0
            .push(c2s != 0, bytes, &mut |dir, bytes| {
                anyhow::ensure!(
                    unsafe { send(user, u8::from(dir), bytes.as_ptr(), bytes.len()) } == 0,
                    "transport failed"
                );
                Ok(())
            });
        if result.is_ok() { 0 } else { -1 }
    }))
    .unwrap_or(-1)
}

/// # Safety
/// Context is exclusively borrowed and callback obeys the header contract.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ap_engine_tick(
    engine: *mut ApEngine,
    send: Option<ApSend>,
    user: *mut c_void,
) -> i32 {
    if engine.is_null() || send.is_none() {
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let send = send.unwrap();
        let result = unsafe { &mut *engine }.0.tick(&mut |dir, bytes| {
            anyhow::ensure!(
                unsafe { send(user, u8::from(dir), bytes.as_ptr(), bytes.len()) } == 0,
                "transport failed"
            );
            Ok(())
        });
        if result.is_ok() { 0 } else { -1 }
    }))
    .unwrap_or(-1)
}

/// # Safety
/// Context is exclusively borrowed. Caller owns the returned buffer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ap_engine_snapshot(engine: *mut ApEngine) -> ApBuffer {
    if engine.is_null() {
        return ApBuffer::empty();
    }
    catch_unwind(AssertUnwindSafe(|| {
        let engine = &mut unsafe { &mut *engine }.0;
        if !engine.take_dirty() {
            return ApBuffer::empty();
        }
        let Ok(bytes) = serde_json::to_vec(&engine.snapshot()) else {
            return ApBuffer::empty();
        };
        let mut bytes = bytes.into_boxed_slice();
        let buffer = ApBuffer {
            data: bytes.as_mut_ptr(),
            length: bytes.len(),
        };
        std::mem::forget(bytes);
        buffer
    }))
    .unwrap_or_else(|_| ApBuffer::empty())
}

/// Returns only upstream's Kibo count/building-worker summary as a JSON string.
/// Does not consume the inventory dirty flag or expose individual records.
/// # Safety
/// Context is exclusively borrowed. Free the returned buffer with ap_buffer_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ap_engine_summary(engine: *mut ApEngine) -> ApBuffer {
    if engine.is_null() {
        return ApBuffer::empty();
    }
    catch_unwind(AssertUnwindSafe(|| {
        let summary = unsafe { &*engine }.0.snapshot().summary();
        let Ok(bytes) = serde_json::to_vec(&summary) else {
            return ApBuffer::empty();
        };
        let mut bytes = bytes.into_boxed_slice();
        let buffer = ApBuffer {
            data: bytes.as_mut_ptr(),
            length: bytes.len(),
        };
        std::mem::forget(bytes);
        buffer
    }))
    .unwrap_or_else(|_| ApBuffer::empty())
}

/// # Safety
/// Buffer must be returned by ap_engine_snapshot, unmodified, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ap_buffer_free(buffer: ApBuffer) {
    if !buffer.data.is_null() {
        let slice = ptr::slice_from_raw_parts_mut(buffer.data, buffer.length);
        drop(unsafe { Box::from_raw(slice) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    unsafe extern "C" fn accept(_: *mut c_void, _: u8, _: *const u8, _: usize) -> i32 {
        0
    }
    #[test]
    fn rejects_invalid_inputs_and_handles_lifecycle() {
        unsafe {
            assert_eq!(
                ap_engine_push(
                    ptr::null_mut(),
                    1,
                    ptr::null(),
                    0,
                    Some(accept),
                    ptr::null_mut()
                ),
                -1
            );
            let engine = ap_engine_new();
            assert!(!engine.is_null());
            let summary = ap_engine_summary(engine);
            assert_eq!(
                slice::from_raw_parts(summary.data, summary.length),
                b"\"0 Kibos received.\""
            );
            ap_buffer_free(summary);
            assert!(ap_engine_summary(ptr::null_mut()).data.is_null());
            assert_eq!(
                ap_engine_push(engine, 2, ptr::null(), 0, Some(accept), ptr::null_mut()),
                -1
            );
            assert_eq!(
                ap_engine_push(engine, 1, ptr::null(), 1, Some(accept), ptr::null_mut()),
                -1
            );
            assert_eq!(
                ap_engine_push(engine, 1, ptr::null(), 0, Some(accept), ptr::null_mut()),
                0
            );
            assert!(ap_engine_snapshot(engine).data.is_null());
            ap_engine_free(engine);
            ap_engine_free(ptr::null_mut());
            ap_buffer_free(ApBuffer::empty());
        }
    }
}
