use std::sync::atomic::{compiler_fence, Ordering};

/// 32-byte Vault Master Key held on the heap at a stable address.
/// - best-effort `mlock` + `MADV_DONTDUMP` (unix)
/// - volatile zeroize + compiler fence on drop
pub struct Vmk {
    bytes: Box<[u8; 32]>,
    locked: bool,
}

impl Vmk {
    pub fn new(bytes: [u8; 32]) -> Self {
        let b = Box::new(bytes);
        #[cfg(unix)]
        let locked = {
            let ptr = b.as_ptr() as *const libc::c_void;
            let len = 32usize;
            let ok1 = unsafe { libc::mlock(ptr, len) } == 0;
            // best effort; ignore failure
            unsafe {
                libc::madvise(ptr as *mut libc::c_void, len, libc::MADV_DONTDUMP);
            }
            ok1
        };
        #[cfg(not(unix))]
        let locked = false;
        Self { bytes: b, locked }
    }

    pub fn from_slice(s: &[u8]) -> crate::error::Result<Self> {
        if s.len() != 32 {
            return Err(crate::error::CbxError::Corrupted);
        }
        let mut arr = [0u8; 32];
        arr.copy_from_slice(s);
        Ok(Self::new(arr))
    }

    pub fn as_bytes(&self) -> &[u8; 32] {
        &self.bytes
    }

    pub fn is_locked(&self) -> bool {
        self.locked
    }
}

impl Drop for Vmk {
    fn drop(&mut self) {
        for b in self.bytes.iter_mut() {
            unsafe { std::ptr::write_volatile(b, 0) };
        }
        compiler_fence(Ordering::SeqCst);
        #[cfg(unix)]
        if self.locked {
            unsafe {
                libc::munlock(self.bytes.as_ptr() as *const libc::c_void, 32);
            }
        }
    }
}

/// Zeroize any byte buffer with volatile writes.
pub fn wipe(buf: &mut [u8]) {
    for b in buf.iter_mut() {
        unsafe { std::ptr::write_volatile(b, 0) };
    }
    compiler_fence(Ordering::SeqCst);
}
