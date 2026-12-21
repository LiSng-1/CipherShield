//! Opaque session registry (u64 handle -> Vmk).
//! Handles never expose key bytes. Each record also remembers how the session
//! was opened (password / recovery key), which `vault.meta` slot it was opened
//! from, and the loopback services started through it, so `close` can tear all
//! of that down together.

use crate::error::{CbxError, Result};
use crate::mem::Vmk;
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{LazyLock, Mutex};

/// How a session's VMK was unwrapped. Only a recovery-key session may rebuild
/// the password slot (`cbx_meta_reset_password`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Origin {
    Password,
    Recovery,
}

struct Session {
    vmk: Vmk,
    origin: Origin,
    /// `vault_id` of the meta this VMK was unwrapped from (may be empty for
    /// raw `open(vmk)` handles created by tests/helpers).
    vault_id: String,
    /// Fingerprint of the sealed slot this VMK was unwrapped from (see
    /// `VaultMeta::slot_fingerprint`). `None` only for raw `open(vmk)` handles.
    slot_fp: Option<[u8; 32]>,
    /// Loopback service ports started through this handle, in start order.
    loopback_ports: Vec<u16>,
}

static SESSIONS: LazyLock<Mutex<HashMap<u64, Session>>> = LazyLock::new(|| Mutex::new(HashMap::new()));
static NEXT_ID: AtomicU64 = AtomicU64::new(1);

/// Raw open used by tests/helpers: password origin, no vault/meta binding.
pub fn open(vmk: Vmk) -> u64 {
    open_with(vmk, Origin::Password, "", None)
}

/// Open a session bound to the vault slot the VMK was unwrapped from.
pub fn open_with(vmk: Vmk, origin: Origin, vault_id: &str, slot_fp: Option<[u8; 32]>) -> u64 {
    let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
    SESSIONS.lock().unwrap().insert(
        id,
        Session {
            vmk,
            origin,
            vault_id: vault_id.to_string(),
            slot_fp,
            loopback_ports: Vec::new(),
        },
    );
    id
}

/// Stops every loopback service of a closed session (each stop joins its
/// accept/worker threads and wipes the object's segment cache).
fn stop_ports(ports: Vec<u16>) {
    for port in ports {
        crate::loopback::stop(port);
    }
}

/// Drops the Vmk (volatile zeroize + munlock), stops every loopback service
/// started through this handle and wipes its cache before returning.
pub fn close(id: u64) -> bool {
    let removed = {
        SESSIONS.lock().unwrap().remove(&id)
    };
    match removed {
        Some(s) => {
            stop_ports(s.loopback_ports);
            true
        }
        None => false,
    }
}

pub fn with_vmk<R>(id: u64, f: impl FnOnce(&Vmk) -> Result<R>) -> Result<R> {
    let guard = SESSIONS.lock().unwrap();
    let session = guard.get(&id).ok_or(CbxError::BadSession)?;
    f(&session.vmk)
}

/// VMK access for meta-maintenance operations (recovery-slot add, recovery
/// reset): the target meta must be the vault the session was opened from and
/// must still contain the sealed slot that yielded the session VMK.
///
/// - `required_origin`: e.g. `Some(Origin::Recovery)` for password reset.
///   A wrong origin is `BadSession` (13).
/// - vault ids: when both are non-empty they must match; a legacy/empty v1
///   vault id falls back to the slot fingerprint alone.
/// - `slot_fp(origin)` supplies the target meta's fingerprint for the session's
///   own origin (password slots and recovery slots live in separate domains).
///   A mismatch is `Corrupted` (6), same code the other cross-vault checks use.
pub fn with_vmk_checked<R>(
    id: u64,
    vault_id: &str,
    slot_fp: impl FnOnce(Origin) -> Option<[u8; 32]>,
    required_origin: Option<Origin>,
    f: impl FnOnce(&Vmk) -> Result<R>,
) -> Result<R> {
    let guard = SESSIONS.lock().unwrap();
    let session = guard.get(&id).ok_or(CbxError::BadSession)?;
    if let Some(req) = required_origin {
        if session.origin != req {
            return Err(CbxError::BadSession);
        }
    }
    if !session.vault_id.is_empty() && !vault_id.is_empty() && session.vault_id != vault_id {
        return Err(CbxError::Corrupted);
    }
    let target_fp = slot_fp(session.origin);
    let slot_matches = matches!((session.slot_fp, target_fp), (Some(a), Some(b)) if a == b);
    if !slot_matches {
        return Err(CbxError::Corrupted);
    }
    f(&session.vmk)
}

pub fn active_count() -> usize {
    SESSIONS.lock().unwrap().len()
}

/// Stop owned loopback services before dropping every session VMK.
pub fn close_all() {
    let sessions: Vec<Session> = SESSIONS.lock().unwrap().drain().map(|(_, s)| s).collect();
    for s in sessions {
        stop_ports(s.loopback_ports);
    }
}

/// Register a loopback port with its owning session. Returns `false` when the
/// session was closed concurrently; the caller must then stop the service.
pub fn register_loopback(id: u64, port: u16) -> bool {
    match SESSIONS.lock().unwrap().get_mut(&id) {
        Some(session) => {
            session.loopback_ports.push(port);
            true
        }
        None => false,
    }
}

/// Forget a port that was stopped explicitly (keeps session close idempotent
/// even if the OS later reuses the port number for another session).
pub fn unregister_loopback(id: u64, port: u16) {
    if let Some(session) = SESSIONS.lock().unwrap().get_mut(&id) {
        session.loopback_ports.retain(|p| *p != port);
    }
}
