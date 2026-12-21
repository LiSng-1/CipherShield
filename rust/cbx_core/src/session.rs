//! Opaque session registry (u64 handle -> Vmk). Handles never expose key bytes.

use crate::error::{CbxError, Result};
use crate::mem::Vmk;
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{LazyLock, Mutex};

static SESSIONS: LazyLock<Mutex<HashMap<u64, Vmk>>> = LazyLock::new(|| Mutex::new(HashMap::new()));
static NEXT_ID: AtomicU64 = AtomicU64::new(1);

pub fn open(vmk: Vmk) -> u64 {
    let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
    SESSIONS.lock().unwrap().insert(id, vmk);
    id
}

/// Drops the Vmk (volatile zeroize + munlock).
pub fn close(id: u64) -> bool {
    SESSIONS.lock().unwrap().remove(&id).is_some()
}

pub fn with_vmk<R>(id: u64, f: impl FnOnce(&Vmk) -> Result<R>) -> Result<R> {
    let guard = SESSIONS.lock().unwrap();
    let vmk = guard.get(&id).ok_or(CbxError::BadSession)?;
    f(vmk)
}

pub fn active_count() -> usize {
    SESSIONS.lock().unwrap().len()
}

pub fn close_all() {
    SESSIONS.lock().unwrap().clear();
}
