//! Step 4-A vector suite: vault v2 hardware-bound key hierarchy, parser layering,
//! migration / reset, and the v2 FFI contract (design §3–§5, §9.1, §10.1 Phase 4-A).
//!
//! All tests use the fast TEST KDF tier (1024 KiB, t=1, p=1). The hardware secret
//! `H` is a literal 32-byte value here; the real Keystore wrap/unwrap lives in the
//! Android layer and is exercised by the Dart fake + device smoke tests instead.
//! `hardware_slot.ct` is opaque to Rust, so most tests use a syntactically valid
//! placeholder (12-byte nonce / 48-byte ct hex) as produced by the native layer.

use cbx_core::ffi::*;
use cbx_core::format::{decrypt_object_bytes, encrypt_object_bytes, Manifest};
use cbx_core::kdf::{derive_slot_key, derive_slot_key_v2, hkdf32, hkdf_extract32, KdfParams};
use cbx_core::mem::Vmk;
use cbx_core::vault::{
    aad_password_v2, create_vault, create_vault_v2, generate_recovery_key, generate_vault_id_v2,
    is_v2_vault_id, validate_v2_vault_id, HardwareSlot, LockShortcut, VaultMeta,
    AAD_PASSWORD_V2_PREFIX, META_SCHEMA_V1, META_SCHEMA_V2,
};
use cbx_core::session;

const T: KdfParams = KdfParams::TEST;
const PW: &str = "correct horse battery staple";
const PW_NEW: &str = "a brand new master password 42";
const DURESS: &str = "duress-password-8";
const DELETE: &str = "delete-password-8";
const H_A: [u8; 32] = [0x22; 32];
const H_B: [u8; 32] = [0x33; 32];
const ID_A: &str = "v2-0123456789abcdef";
const ID_B: &str = "v2-abcdef0123456789";
const ID_C: &str = "v2-fedcba9876543210";

// ------------------------- helpers -------------------------

/// The FFI/session registry is process-global; serialize the tests in this file
/// so `cbx_session_count()` assertions are deterministic.
fn serial() -> std::sync::MutexGuard<'static, ()> {
    static LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    LOCK.lock().unwrap_or_else(|e| e.into_inner())
}

fn expect_code<T>(r: cbx_core::Result<T>, expected: i32) {
    match r {
        Ok(_) => panic!("expected error code {expected}, got Ok"),
        Err(e) => assert_eq!(e.code(), expected, "unexpected error: {e}"),
    }
}

fn json_of(m: &VaultMeta) -> String {
    m.to_json().unwrap()
}

fn val_of(m: &VaultMeta) -> serde_json::Value {
    serde_json::to_value(m).unwrap()
}

fn str_of(v: &serde_json::Value) -> String {
    serde_json::to_string(v).unwrap()
}

/// Syntactically valid opaque hardware slot placeholder (Rust never decrypts it).
fn hw_slot(seed: u8) -> HardwareSlot {
    HardwareSlot {
        v: 1,
        nonce: hex::encode([seed; 12]),
        ct: hex::encode([seed.wrapping_mul(3).wrapping_add(1); 48]),
    }
}

fn hw_slot_json(seed: u8) -> String {
    serde_json::to_string(&hw_slot(seed)).unwrap()
}

fn v2() -> (VaultMeta, Vmk) {
    create_vault_v2(PW, T, ID_A, &H_A, hw_slot(1)).unwrap()
}

/// v1 vault with recovery slot, duress, delete, non-zero fail_count and a meta_tag.
fn v1_rich() -> (VaultMeta, Vmk, String) {
    let (mut m, k) = create_vault(PW, T).unwrap();
    let rk = generate_recovery_key().unwrap();
    m.add_recovery_slot(&k, &rk).unwrap();
    m.set_duress(DURESS).unwrap();
    m.set_delete(DELETE).unwrap();
    m.fail_count = 7;
    m.meta_tag = Some("ks-hmac-sha256:v1:opaque-native-value".into());
    (m, k, rk)
}

/// v2 vault with recovery slot, duress, delete, non-zero fail_count and a meta_tag.
fn v2_rich() -> (VaultMeta, Vmk, String) {
    let (mut m, k) = v2();
    let rk = generate_recovery_key().unwrap();
    m.add_recovery_slot(&k, &rk).unwrap();
    m.set_duress_v2(DURESS, &H_A).unwrap();
    m.set_delete_v2(DELETE, &H_A).unwrap();
    m.fail_count = 5;
    m.meta_tag = Some("ks-hmac-sha256:v1:opaque-native-value".into());
    (m, k, rk)
}

/// Body of the first function whose signature line starts with `signature`.
fn fn_body<'a>(src: &'a str, signature: &str) -> &'a str {
    let start = src.find(signature).unwrap_or_else(|| panic!("missing {signature}"));
    let rest = &src[start..];
    let marker = "\n    }\n";
    let end = rest.find(marker).expect("function end marker") + marker.len();
    &rest[..end]
}

// ----- FFI wrappers (free Rust-allocated outputs only on success) -----

fn take_buf(ptr: *mut u8, len: usize) -> Vec<u8> {
    let v = unsafe { std::slice::from_raw_parts(ptr, len).to_vec() };
    unsafe { cbx_free(ptr, len) };
    v
}

fn ffi_vault_id() -> (i32, Option<String>) {
    let mut p: *mut u8 = std::ptr::null_mut();
    let mut l = 0usize;
    let rc = unsafe { cbx_vault_id_generate(&mut p, &mut l) };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(p, l)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_create_v1(pass: &str) -> (i32, Option<String>, u64) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let mut h = 0u64;
    let rc = unsafe { cbx_create_vault(pass.as_ptr(), pass.len(), T.m_kib, T.t, T.p, &mut mp, &mut ml, &mut h) };
    let meta = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, meta, h)
}

fn ffi_create_v2(pass: &str, vault_id: &str, hw: &[u8], slot_json: &str) -> (i32, Option<String>, u64) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let mut h = 0u64;
    let rc = unsafe {
        cbx_create_vault_v2(
            pass.as_ptr(), pass.len(), T.m_kib, T.t, T.p,
            vault_id.as_ptr(), vault_id.len(),
            hw.as_ptr(), hw.len(),
            slot_json.as_ptr(), slot_json.len(),
            &mut mp, &mut ml, &mut h,
        )
    };
    let meta = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, meta, h)
}

fn ffi_unlock(meta: &str, pass: &str) -> (i32, u64) {
    let mut h = 0u64;
    let rc = unsafe { cbx_unlock(meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), &mut h) };
    (rc, h)
}

fn ffi_unlock_v2(meta: &str, pass: &str, hw: Option<&[u8]>) -> (i32, u64) {
    let mut h = 0u64;
    let (hp, hl) = match hw {
        Some(x) => (x.as_ptr(), x.len()),
        None => (std::ptr::null(), 0),
    };
    let rc = unsafe { cbx_unlock_v2(meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), hp, hl, &mut h) };
    (rc, h)
}

fn ffi_unlock_recovery(meta: &str, key: &str) -> (i32, u64) {
    let mut h = 0u64;
    let rc = unsafe { cbx_unlock_with_recovery(meta.as_ptr(), meta.len(), key.as_ptr(), key.len(), &mut h) };
    (rc, h)
}

fn ffi_precheck(meta: &str, pass: &str) -> i32 {
    unsafe { cbx_meta_precheck_password(meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len()) }
}

fn ffi_close(handle: u64) -> i32 {
    unsafe { cbx_close(handle) }
}

fn ffi_add_recovery(handle: u64, meta: &str, key: &str) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let rc = unsafe {
        cbx_meta_add_recovery(handle, meta.as_ptr(), meta.len(), key.as_ptr(), key.len(), &mut mp, &mut ml)
    };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_set_duress_v1(meta: &str, duress: &str) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let rc = unsafe {
        cbx_meta_set_duress(meta.as_ptr(), meta.len(), duress.as_ptr(), duress.len(), &mut mp, &mut ml)
    };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_set_delete_v1(meta: &str, delete: &str) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let rc = unsafe {
        cbx_meta_set_delete(meta.as_ptr(), meta.len(), delete.as_ptr(), delete.len(), &mut mp, &mut ml)
    };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_change_password_v1(handle: u64, meta: &str, old: &str, new: &str) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let rc = unsafe {
        cbx_meta_change_password(
            handle, meta.as_ptr(), meta.len(), old.as_ptr(), old.len(), new.as_ptr(), new.len(), &mut mp, &mut ml,
        )
    };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_clear_duress(meta: &str) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let rc = unsafe { cbx_meta_clear_duress(meta.as_ptr(), meta.len(), &mut mp, &mut ml) };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_clear_delete(meta: &str) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let rc = unsafe { cbx_meta_clear_delete(meta.as_ptr(), meta.len(), &mut mp, &mut ml) };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_enable_hardware(
    handle: u64,
    meta: &str,
    pass: &str,
    new_id: &str,
    hw: &[u8],
    slot_json: &str,
) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let rc = unsafe {
        cbx_meta_enable_hardware(
            handle, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(),
            new_id.as_ptr(), new_id.len(), hw.as_ptr(), hw.len(),
            slot_json.as_ptr(), slot_json.len(), &mut mp, &mut ml,
        )
    };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_change_password_v2(handle: u64, meta: &str, hw: &[u8], old: &str, new: &str) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let rc = unsafe {
        cbx_meta_change_password_v2(
            handle, meta.as_ptr(), meta.len(), hw.as_ptr(), hw.len(), old.as_ptr(), old.len(),
            new.as_ptr(), new.len(), &mut mp, &mut ml,
        )
    };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_reset_password(
    handle: u64,
    meta: &str,
    new_pw: &str,
    hw: Option<&[u8]>,
    slot: Option<&str>,
    new_id: Option<&str>,
) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let (hp, hl) = match hw {
        Some(x) => (x.as_ptr(), x.len()),
        None => (std::ptr::null(), 0),
    };
    let (sp, sl) = match slot {
        Some(x) => (x.as_ptr(), x.len()),
        None => (std::ptr::null(), 0),
    };
    let (ip, il) = match new_id {
        Some(x) => (x.as_ptr(), x.len()),
        None => (std::ptr::null(), 0),
    };
    let rc = unsafe {
        cbx_meta_reset_password(
            handle, meta.as_ptr(), meta.len(), new_pw.as_ptr(), new_pw.len(), hp, hl, sp, sl, ip, il, &mut mp, &mut ml,
        )
    };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_set_duress_v2(meta: &str, hw: &[u8], duress: &str) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let rc = unsafe {
        cbx_meta_set_duress_v2(meta.as_ptr(), meta.len(), hw.as_ptr(), hw.len(), duress.as_ptr(), duress.len(), &mut mp, &mut ml)
    };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

fn ffi_set_delete_v2(meta: &str, hw: &[u8], delete: &str) -> (i32, Option<String>) {
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let rc = unsafe {
        cbx_meta_set_delete_v2(meta.as_ptr(), meta.len(), hw.as_ptr(), hw.len(), delete.as_ptr(), delete.len(), &mut mp, &mut ml)
    };
    let s = if rc == 0 { Some(String::from_utf8(take_buf(mp, ml)).unwrap()) } else { None };
    (rc, s)
}

// Raw entry points used only for NULL-pointer / argument-validation tests.
#[allow(clippy::too_many_arguments)]
unsafe fn raw_create_v2(
    pass: *const u8, pass_len: usize,
    vault_id: *const u8, vault_id_len: usize,
    hw: *const u8, hw_len: usize,
    slot: *const u8, slot_len: usize,
    out_meta: *mut *mut u8, out_meta_len: *mut usize, out_handle: *mut u64,
) -> i32 {
    cbx_create_vault_v2(
        pass, pass_len, T.m_kib, T.t, T.p, vault_id, vault_id_len, hw, hw_len, slot, slot_len, out_meta, out_meta_len,
        out_handle,
    )
}

#[allow(clippy::too_many_arguments)]
unsafe fn raw_enable(
    handle: u64,
    meta: *const u8, meta_len: usize,
    pass: *const u8, pass_len: usize,
    new_id: *const u8, new_id_len: usize,
    hw: *const u8, hw_len: usize,
    slot: *const u8, slot_len: usize,
    out_meta: *mut *mut u8, out_meta_len: *mut usize,
) -> i32 {
    cbx_meta_enable_hardware(
        handle, meta, meta_len, pass, pass_len, new_id, new_id_len, hw, hw_len, slot, slot_len, out_meta, out_meta_len,
    )
}

#[allow(clippy::too_many_arguments)]
unsafe fn raw_change_v2(
    handle: u64,
    meta: *const u8, meta_len: usize,
    hw: *const u8, hw_len: usize,
    old: *const u8, old_len: usize,
    new: *const u8, new_len: usize,
    out_meta: *mut *mut u8, out_meta_len: *mut usize,
) -> i32 {
    cbx_meta_change_password_v2(handle, meta, meta_len, hw, hw_len, old, old_len, new, new_len, out_meta, out_meta_len)
}

#[allow(clippy::too_many_arguments)]
unsafe fn raw_reset(
    handle: u64,
    meta: *const u8, meta_len: usize,
    new: *const u8, new_len: usize,
    hw: *const u8, hw_len: usize,
    slot: *const u8, slot_len: usize,
    new_id: *const u8, new_id_len: usize,
    out_meta: *mut *mut u8, out_meta_len: *mut usize,
) -> i32 {
    cbx_meta_reset_password(
        handle, meta, meta_len, new, new_len, hw, hw_len, slot, slot_len, new_id, new_id_len, out_meta, out_meta_len,
    )
}

// ------------------------- 1. KDF / HKDF vectors (design §3.1, §3.3) -------------------------

#[test]
fn kdf_v2_vectors_and_domain_separation() {
    let _g = serial();
    let master = [0x11u8; 32];
    let h = [0x22u8; 32];
    let mut ikm = [0u8; 64];
    ikm[..32].copy_from_slice(&master);
    ikm[32..].copy_from_slice(&h);

    // PRK = HMAC-SHA256(key="cbx/vault/v2", msg=master||H)
    assert_eq!(
        hex::encode(hkdf_extract32(b"cbx/vault/v2", &ikm)),
        "8b61396461e3eb9e2e0e5b798ea92bdb0d3fa1a7dc24fd4315aed92f374cd359"
    );
    // KEK_v2 = HKDF-Expand(PRK, "cbx/slot-key/v2", 32)
    assert_eq!(
        hex::encode(derive_slot_key_v2(&master, &h)),
        "7658d16bb589b68c09ef1c2114ec7a93938070ca0e81947e63980510f6de7c9a"
    );
    // v1 control: same master, H does not participate
    assert_eq!(
        hex::encode(hkdf32(&[], &master, b"cbx/slot-key/v1")),
        "8138c88e11c760e244f78fe3a5b7a01b6aca1ffc50cd5533055324363572298f"
    );
    // v2 AAD binds the vault id
    assert_eq!(
        hex::encode(aad_password_v2("v2-0123456789abcdef")),
        "6362782f7661756c742f70617373776f72642d736c6f742f76323a76322d30313233343536373839616263646566"
    );
    assert_eq!(&aad_password_v2(ID_A)[..AAD_PASSWORD_V2_PREFIX.len()], AAD_PASSWORD_V2_PREFIX.as_bytes());
    assert_ne!(aad_password_v2(ID_A), aad_password_v2(ID_B));
    assert_eq!(AAD_PASSWORD_V2_PREFIX, "cbx/vault/password-slot/v2:");

    // Changing H changes the KEK; the v2 KEK is never the v1 KEK.
    let mut h_flipped = h;
    h_flipped[0] ^= 0x01;
    assert_ne!(derive_slot_key_v2(&master, &h), derive_slot_key_v2(&master, &h_flipped));
    assert_ne!(derive_slot_key_v2(&master, &h), derive_slot_key_v2(&[0x12u8; 32], &h));
    let v1_kek = hkdf32(&[], &master, b"cbx/slot-key/v1");
    assert_ne!(derive_slot_key_v2(&master, &h), v1_kek);
    // derive_slot_key (v1) == argon2 master + HKDF v1
    let salt = [7u8; 16];
    let v1_direct = derive_slot_key(b"pw", &salt, T).unwrap();
    let master_from_argon = cbx_core::kdf::argon2id_raw(b"pw", &salt, T).unwrap();
    assert_eq!(v1_direct, hkdf32(&[], &master_from_argon, b"cbx/slot-key/v1"));
}

// ------------------------- 2. v2 create / unlock -------------------------

#[test]
fn v2_create_and_unlock_roundtrip() {
    let _g = serial();
    let (mut m, vmk) = create_vault_v2(PW, T, ID_A, &H_A, hw_slot(1)).unwrap();
    assert_eq!(m.schema, META_SCHEMA_V2);
    assert_eq!(m.vault_id, ID_A);
    assert_eq!(m.hardware_slot, Some(hw_slot(1)));
    assert_eq!(m.kdf.m_kib, T.m_kib);
    assert!(m.recovery_slot.is_none());
    assert!(m.duress.is_none());
    assert!(m.delete.is_none());
    assert_eq!(m.fail_count, 0);
    assert!(is_v2_vault_id(&m.vault_id));
    validate_v2_vault_id(ID_A).unwrap();

    let json = json_of(&m);
    assert!(json.contains("\"schema\":2"));
    assert!(json.contains("\"hardware_slot\""));
    // The hardware secret itself never appears in the meta.
    assert!(!json.contains(&hex::encode(H_A)));
    assert!(!json.contains(&hex::encode_upper(H_A)));
    assert_eq!(VaultMeta::from_json(&json).unwrap(), m);
    assert_eq!(VaultMeta::from_json_lenient(&json).unwrap(), m);

    // Correct password + H -> same VMK.
    assert_eq!(m.unlock_v2(PW, &H_A).unwrap().as_bytes(), vmk.as_bytes());
    // Wrong password or wrong H or both -> BadPassword (8), never a different VMK.
    expect_code(m.unlock_v2("wrong password", &H_A), 8);
    expect_code(m.unlock_v2(PW, &H_B), 8);
    expect_code(m.unlock_v2("wrong password", &H_B), 8);
    expect_code(m.unlock_v2("", &H_A), 8);
    // H alone without the password still has to pay for Argon2; it is not a bypass.
    expect_code(m.unlock_v2("", &H_B), 8);

    // v1 API refuses a v2 meta with 17 before probing any verifier/slot.
    expect_code(m.unlock(PW), 17);
    expect_code(m.unlock(DURESS), 17);
    expect_code(m.change_password(PW, PW_NEW), 17);
    expect_code(m.set_duress(DURESS), 17);
    expect_code(m.set_delete(DELETE), 17);

    // Rust never reads meta_tag: a tampered tag does not change the verdict.
    let mut tagged = m.clone();
    tagged.meta_tag = Some("tampered-bogus-tag".into());
    assert_eq!(tagged.unlock_v2(PW, &H_A).unwrap().as_bytes(), vmk.as_bytes());
    expect_code(tagged.unlock_v2("wrong password", &H_A), 8);

    // Two v2 vaults with the same password/H/id still have different VMKs and salts.
    let (m_other, vmk_other) = create_vault_v2(PW, T, ID_A, &H_A, hw_slot(1)).unwrap();
    assert_ne!(m_other.password_slot, m.password_slot);
    assert_ne!(m_other.argon_salt, m.argon_salt);
    assert_ne!(vmk_other.as_bytes(), vmk.as_bytes());

    // A v1 meta handed to v2 APIs is a structural Meta (10) error, not HardwareRequired.
    let (mut v1m, _) = create_vault(PW, T).unwrap();
    expect_code(v1m.unlock_v2(PW, &H_A), 10);
    expect_code(v1m.change_password_v2(PW, PW_NEW, &H_A), 10);
    expect_code(v1m.set_duress_v2(DURESS, &H_A), 10);
    expect_code(v1m.set_delete_v2(DELETE, &H_A), 10);
    expect_code(v1m.require_v2_hw().map(|_| ()), 10);
    assert_eq!(v1m.precheck(PW).unwrap(), None);
}

#[test]
fn v2_creation_rejects_bad_vault_ids_and_hardware_slots() {
    let _g = serial();
    for bad in [
        "",
        "v-0123456789abcdef",
        "v2-",
        "v2-0123456789abcde",
        "v2-0123456789abcdef0",
        "v2-0123456789ABCDEF",
        "v2-0123456789abcdeg",
        "v2_0123456789abcdef",
        " v2-0123456789abcdef",
        "v2-0123456789abcdef ",
        "v2-0123456789abcde\u{0}",
    ] {
        expect_code(create_vault_v2(PW, T, bad, &H_A, hw_slot(1)), 10);
        expect_code(validate_v2_vault_id(bad), 10);
    }
    validate_v2_vault_id(ID_A).unwrap();
    validate_v2_vault_id("v2-0000000000000000").unwrap();
    validate_v2_vault_id("v2-ffffffffffffffff").unwrap();

    // Generated ids: v2- + 16 lowercase hex, unique across 32 draws.
    let mut seen = std::collections::HashSet::new();
    for _ in 0..32 {
        let id = generate_vault_id_v2().unwrap();
        assert_eq!(id.len(), 19, "bad generated id {id}");
        assert!(id.starts_with("v2-"));
        assert!(id[3..].bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)));
        validate_v2_vault_id(&id).unwrap();
        assert!(seen.insert(id));
    }
    let (rc, ffi_id) = ffi_vault_id();
    assert_eq!(rc, 0);
    validate_v2_vault_id(&ffi_id.unwrap()).unwrap();

    // Bad hardware slots never create a vault.
    let slots: Vec<HardwareSlot> = vec![
        HardwareSlot { v: 0, ..hw_slot(1) },
        HardwareSlot { v: 2, ..hw_slot(1) },
        HardwareSlot { v: 1, nonce: hex::encode([1u8; 11]), ct: hex::encode([1u8; 48]) },
        HardwareSlot { v: 1, nonce: hex::encode([1u8; 13]), ct: hex::encode([1u8; 48]) },
        HardwareSlot { v: 1, nonce: "zz".repeat(12), ct: hex::encode([1u8; 48]) },
        HardwareSlot { v: 1, nonce: String::new(), ct: hex::encode([1u8; 48]) },
        HardwareSlot { v: 1, nonce: hex::encode([1u8; 12]), ct: hex::encode([1u8; 47]) },
        HardwareSlot { v: 1, nonce: hex::encode([1u8; 12]), ct: hex::encode([1u8; 49]) },
        HardwareSlot { v: 1, nonce: hex::encode([1u8; 12]), ct: hex::encode([1u8; 32]) },
        HardwareSlot { v: 1, nonce: hex::encode([1u8; 12]), ct: "zz".repeat(48) },
        HardwareSlot { v: 1, nonce: hex::encode([1u8; 12]), ct: String::new() },
    ];
    for slot in slots {
        expect_code(slot.validate(), 10);
        expect_code(create_vault_v2(PW, T, ID_A, &H_A, slot), 10);
    }
    assert!(HardwareSlot::from_json("{}").is_err());
    assert!(HardwareSlot::from_json("not json").is_err());
    expect_code(HardwareSlot::from_json("{\"v\":2,\"nonce\":\"00\",\"ct\":\"00\"}").map(|_| ()), 10);
    HardwareSlot::from_json(&serde_json::to_string(&hw_slot(1)).unwrap()).unwrap();

    // Empty password / invalid KDF params behave like v1 creation.
    expect_code(create_vault_v2("", T, ID_A, &H_A, hw_slot(1)), 10);
    expect_code(create_vault_v2(PW, KdfParams { m_kib: 0, t: 0, p: 0 }, ID_A, &H_A, hw_slot(1)), 3);
}

// ------------------------- 3. JSON compatibility / parser layering -------------------------

#[test]
fn v1_metadata_json_is_unchanged_and_parsers_are_layered() {
    let _g = serial();
    let (m, _k) = create_vault(PW, T).unwrap();
    let json = json_of(&m);
    // v1 serialization is byte-compatible: no hardware_slot, original field order.
    assert!(!json.contains("hardware_slot"));
    let order = ["\"schema\"", "\"vault_id\"", "\"kdf\"", "\"argon_salt\"", "\"password_slot\"", "\"recovery_slot\"", "\"recovery_salt\"", "\"duress\"", "\"fail_count\""];
    let mut last = 0usize;
    for key in order {
        let at = json.find(key).unwrap_or_else(|| panic!("missing {key} in {json}"));
        assert!(at >= last, "field order changed at {key}");
        last = at;
    }
    assert!(!json.contains("delete") || m.delete.is_some());
    assert!(!json.contains("meta_tag"));
    assert_eq!(VaultMeta::from_json(&json).unwrap(), m);
    assert_eq!(VaultMeta::from_json_lenient(&json).unwrap(), m);

    // With delete + meta_tag the v1 order stays delete -> fail_count -> meta_tag.
    let (rich, _, _) = v1_rich();
    let rjson = json_of(&rich);
    assert!(rjson.find("\"duress\"").unwrap() < rjson.find("\"delete\"").unwrap());
    assert!(rjson.find("\"delete\"").unwrap() < rjson.find("\"fail_count\"").unwrap());
    assert!(rjson.find("\"fail_count\"").unwrap() < rjson.find("\"meta_tag\"").unwrap());
    assert!(!rjson.contains("hardware_slot"));
    assert_eq!(VaultMeta::from_json(&rjson).unwrap(), rich);
    assert_eq!(VaultMeta::from_json_lenient(&rjson).unwrap(), rich);

    // Legacy 1.2.0 placeholder `fail_count_tag:null` is ignored on read for v1 and v2.
    let legacy_v1 = rjson.replacen("\"fail_count\":7", "\"fail_count\":7,\"fail_count_tag\":null", 1);
    assert!(legacy_v1.contains("fail_count_tag"));
    let parsed = VaultMeta::from_json(&legacy_v1).unwrap();
    assert_eq!(parsed.unlock(PW).unwrap().as_bytes(), rich.unlock(PW).unwrap().as_bytes());
    assert!(!json_of(&parsed).contains("fail_count_tag"));

    // v2 roundtrip + fail_count_tag tolerance.
    let (mut v2m, v2k, _) = v2_rich();
    let v2json = json_of(&v2m);
    assert_eq!(VaultMeta::from_json(&v2json).unwrap(), v2m);
    assert_eq!(VaultMeta::from_json_lenient(&v2json).unwrap(), v2m);
    let legacy_v2 = v2json.replacen("\"fail_count\":5", "\"fail_count\":5,\"fail_count_tag\":null", 1);
    let parsed_v2 = VaultMeta::from_json(&legacy_v2).unwrap();
    assert_eq!(parsed_v2.unlock_v2(PW, &H_A).unwrap().as_bytes(), v2k.as_bytes());
    assert!(!json_of(&parsed_v2).contains("fail_count_tag"));
    // meta_tag is carried verbatim but never consulted.
    v2m.meta_tag = Some("tampered-bogus-tag".into());
    assert_eq!(v2m.unlock_v2(PW, &H_A).unwrap().as_bytes(), v2k.as_bytes());
    expect_code(v2m.unlock_v2("wrong password", &H_A), 8);
    // A bogus tag never turns into an unlock path for v2 either.
    expect_code(v2m.unlock_v2("tampered-bogus-tag", &H_A), 8);
}

#[test]
fn strict_parser_rejects_downgrade_and_broken_hardware_slots() {
    let _g = serial();
    let (base, vmk, rk) = v2_rich();
    let parse_strict = |v: &serde_json::Value| VaultMeta::from_json(&str_of(v));
    let parse_lenient = |v: &serde_json::Value| VaultMeta::from_json_lenient(&str_of(v));

    // (a) schema=2 without hardware_slot: strict 10, lenient ok, recovery + precheck work.
    let mut v = val_of(&base);
    v.as_object_mut().unwrap().remove("hardware_slot");
    expect_code(parse_strict(&v), 10);
    let lenient = parse_lenient(&v).unwrap();
    assert_eq!(lenient.schema, META_SCHEMA_V2);
    expect_code(lenient.unlock_v2(PW, &H_A), 10);
    expect_code(lenient.require_v2_hw().map(|_| ()), 10);
    assert_eq!(lenient.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());
    assert_eq!(lenient.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(lenient.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(ffi_precheck(&str_of(&v), DELETE), 16);
    assert_eq!(ffi_precheck(&str_of(&v), DURESS), 9);

    // (b) schema=1 while still carrying hardware_slot + v2 id (naive downgrade).
    let mut v = val_of(&base);
    v["schema"] = serde_json::json!(1);
    expect_code(parse_strict(&v), 10);
    let mut lenient = parse_lenient(&v).unwrap();
    expect_code(lenient.unlock(PW), 10);
    expect_code(lenient.unlock_v2(PW, &H_A), 10);
    expect_code(lenient.change_password(PW, PW_NEW), 10);
    expect_code(lenient.set_duress("x"), 10);
    expect_code(lenient.set_delete("x"), 10);
    expect_code(lenient.enable_hardware(&H_A, hw_slot(2), ID_B, PW), 10);
    assert_eq!(lenient.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(lenient.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(lenient.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());
    // v1-only FFI on this schema=1 downgrade: strict parse rejects it as Meta (10),
    // so it can never be mistaken for a v1 vault by the old password path.
    let downgraded = str_of(&v);
    let (rc, h) = ffi_unlock(&downgraded, PW);
    assert_eq!(rc, 10);
    assert_eq!(h, 0);

    // (c) schema=1, hardware_slot removed, v2- id kept: strict 10, lenient ok.
    let mut v = val_of(&base);
    v["schema"] = serde_json::json!(1);
    v.as_object_mut().unwrap().remove("hardware_slot");
    expect_code(parse_strict(&v), 10);
    let lenient = parse_lenient(&v).unwrap();
    expect_code(lenient.unlock(PW), 10);
    expect_code(lenient.unlock_v2(PW, &H_A), 10);
    assert_eq!(lenient.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(lenient.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());
    let mut no_hw_reset = lenient.clone();
    expect_code(no_hw_reset.reset_password(None, PW_NEW, None, &vmk), 17);
    expect_code(no_hw_reset.reset_password(None, PW_NEW, Some(ID_C), &vmk), 17);
    assert_eq!(json_of(&no_hw_reset), json_of(&lenient));

    // (d) full downgrade look (schema=1, v- id, no hardware_slot) but the v2
    // password slot is retained: strict parser accepts it as a v1-shaped meta,
    // the v1 KEK then fails GCM (8) - no oracle, no VMK.
    let mut v = val_of(&base);
    v["schema"] = serde_json::json!(1);
    v["vault_id"] = serde_json::json!("v-0123456789abcdef");
    v.as_object_mut().unwrap().remove("hardware_slot");
    let looks_v1 = parse_strict(&v).unwrap();
    expect_code(looks_v1.unlock(PW), 8);
    expect_code(looks_v1.unlock("wrong password"), 8);
    expect_code(looks_v1.unlock_v2(PW, &H_A), 10);
    assert_eq!(looks_v1.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(looks_v1.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(looks_v1.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());
    // Same v2 slot + v1 API without the downgrade marker (schema=1, v- id, no hw):
    // the v1 password slot GCM still fails, so it cannot be opened as v1.
    let looks_v1_json = str_of(&v);
    let (rc, h) = ffi_unlock(&looks_v1_json, DURESS);
    assert_eq!(rc, 9); // verifier hit still short-circuits on a v1-shaped meta
    assert_eq!(h, 0);
    let (rc, h) = ffi_unlock(&looks_v1_json, DELETE);
    assert_eq!(rc, 16);
    assert_eq!(h, 0);
    let (rc, h) = ffi_unlock(&looks_v1_json, PW);
    assert_eq!(rc, 8);
    assert_eq!(h, 0);

    // (e) schema=2 with a non-v2 vault id: strict 10; recovery still works.
    let mut v = val_of(&base);
    v["vault_id"] = serde_json::json!("v-0123456789abcdef");
    expect_code(parse_strict(&v), 10);
    let lenient = parse_lenient(&v).unwrap();
    // The FFI path always uses the strict parser, so it is a structural Meta (10);
    // a direct library call on a lenient-parsed meta reaches GCM: the AAD binds
    // the vault id, so the tag check fails with 8 (BadPassword).
    assert_eq!(ffi_unlock_v2(&str_of(&v), PW, Some(&H_A)).0, 10);
    expect_code(lenient.unlock_v2(PW, &H_A), 8);
    assert_eq!(lenient.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());

    // (f) schema=2 with a *different valid* v2 id: the password-slot AAD binds the
    // vault id, so GCM fails with 8; the recovery slot is independent of it.
    let mut v = val_of(&base);
    v["vault_id"] = serde_json::json!(ID_B);
    let moved = parse_strict(&v).unwrap();
    expect_code(moved.unlock_v2(PW, &H_A), 8);
    assert_eq!(moved.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());

    // (g) unsupported schema: every entry point returns Meta (10).
    let mut v = val_of(&base);
    v["schema"] = serde_json::json!(9);
    expect_code(parse_strict(&v), 10);
    let s = str_of(&v);
    expect_code(VaultMeta::from_json_lenient(&s).map(|_| ()), 10);
    expect_code(VaultMeta::from_json(&s).map(|_| ()), 10);
    assert_eq!(ffi_precheck(&s, DELETE), 10);
    let (rc, h) = ffi_unlock_recovery(&s, &rk);
    assert_eq!(rc, 10);
    assert_eq!(h, 0);
    let (rc, h) = ffi_unlock_v2(&s, PW, Some(&H_A));
    assert_eq!(rc, 10);
    assert_eq!(h, 0);

    // (h) hardware_slot shape errors: strict 10, but precheck / recovery keep working.
    let mut v = val_of(&base);
    v["hardware_slot"]["v"] = serde_json::json!(2);
    expect_code(parse_strict(&v), 10);
    let lenient = parse_lenient(&v).unwrap();
    expect_code(lenient.unlock_v2(PW, &H_A), 10);
    assert_eq!(ffi_precheck(&str_of(&v), DELETE), 16);
    assert_eq!(ffi_precheck(&str_of(&v), DURESS), 9);
    assert_eq!(lenient.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());

    let mut v = val_of(&base);
    v["hardware_slot"]["nonce"] = serde_json::json!(hex::encode([1u8; 11]));
    expect_code(parse_strict(&v), 10);
    let mut v = val_of(&base);
    v["hardware_slot"]["ct"] = serde_json::json!(hex::encode([2u8; 47]));
    expect_code(parse_strict(&v), 10);

    let mut v = val_of(&base);
    v["hardware_slot"]["ct"] = serde_json::json!("zz".repeat(48));
    expect_code(parse_strict(&v), 10);
    let lenient = parse_lenient(&v).unwrap();
    expect_code(lenient.unlock_v2(PW, &H_A), 10);
    assert_eq!(lenient.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(lenient.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());

    // hardware_slot of the wrong JSON type fails serde even in lenient mode.
    let mut v = val_of(&base);
    v["hardware_slot"] = serde_json::json!("opaque");
    expect_code(parse_strict(&v), 10);
    expect_code(parse_lenient(&v), 10);

    // (i) shape-valid but modified ct: Rust only validates the shape; the Keystore
    // GCM failure belongs to the native layer. The password slot itself still
    // requires the real H (wrong H -> 8).
    let mut v = val_of(&base);
    v["hardware_slot"]["ct"] = serde_json::json!(hex::encode([0x5Au8; 48]));
    let m = parse_strict(&v).unwrap();
    assert_eq!(m.unlock_v2(PW, &H_A).unwrap().as_bytes(), vmk.as_bytes());
    expect_code(m.unlock_v2(PW, &H_B), 8);
}

// ------------------------- 4. precheck and short-circuit ordering -------------------------

#[test]
fn precheck_short_circuits_delete_then_duress_without_hardware() {
    let _g = serial();
    // --- v2 rich meta ---
    let (m, _vmk, rk) = v2_rich();
    let json = json_of(&m);
    let count = cbx_session_count();
    assert_eq!(m.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(m.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(m.precheck(PW).unwrap(), None);
    assert_eq!(m.precheck("nope").unwrap(), None);
    assert_eq!(m.precheck("").unwrap(), None);
    assert_eq!(ffi_precheck(&json, DELETE), 16);
    assert_eq!(ffi_precheck(&json, DURESS), 9);
    assert_eq!(ffi_precheck(&json, PW), 0);
    assert_eq!(ffi_precheck(&json, "nope"), 0);
    // precheck never opens a session (no H required, no Keystore call).
    assert_eq!(cbx_session_count(), count);

    // unlock_v2 alone does NOT re-check duress/delete: those passwords are just
    // wrong passwords (8) and never create a session.
    let (rc, h) = ffi_unlock_v2(&json, DURESS, Some(&H_A));
    assert_eq!(rc, 8);
    assert_eq!(h, 0);
    let (rc, h) = ffi_unlock_v2(&json, DELETE, Some(&H_A));
    assert_eq!(rc, 8);
    assert_eq!(h, 0);
    assert_eq!(cbx_session_count(), count);
    expect_code(m.unlock_v2(DURESS, &H_A), 8);
    expect_code(m.unlock_v2(DELETE, &H_A), 8);

    // The v1-only FFI must never see a v2 verifier: it answers 17 before probing.
    let (rc, h) = ffi_unlock(&json, DELETE);
    assert_eq!(rc, 17);
    assert_eq!(h, 0);
    let (rc, h) = ffi_unlock(&json, DURESS);
    assert_eq!(rc, 17);
    assert_eq!(h, 0);
    assert_eq!(cbx_session_count(), count);

    // --- v1 rich meta: old semantics unchanged ---
    let (v1, v1k, v1rk) = v1_rich();
    let v1json = json_of(&v1);
    assert_eq!(v1.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(v1.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(v1.precheck(PW).unwrap(), None);
    assert_eq!(ffi_precheck(&v1json, DELETE), 16);
    assert_eq!(ffi_precheck(&v1json, DURESS), 9);
    assert_eq!(ffi_precheck(&v1json, PW), 0);
    assert_eq!(v1.unlock(PW).unwrap().as_bytes(), v1k.as_bytes());
    expect_code(v1.unlock(DURESS), 9);
    expect_code(v1.unlock(DELETE), 16);
    expect_code(v1.unlock("wrong"), 8);
    let (rc, h) = ffi_unlock(&v1json, DURESS);
    assert_eq!(rc, 9);
    assert_eq!(h, 0);
    let (rc, h) = ffi_unlock(&v1json, DELETE);
    assert_eq!(rc, 16);
    assert_eq!(h, 0);
    assert_eq!(ffi_unlock_recovery(&v1json, &v1rk).0, 0);
    assert_eq!(cbx_session_count(), count + 1); // only the recovery session opened above
    assert_eq!(ffi_close(0), 13); // no-op probe; handle 0 is never valid

    // --- damaged hardware slot must not block delete/duress or recovery ---
    let mut without_hw = val_of(&m);
    without_hw.as_object_mut().unwrap().remove("hardware_slot");
    let without_hw = str_of(&without_hw);
    let mut bad_ct = val_of(&m);
    bad_ct["hardware_slot"]["ct"] = serde_json::json!("zz".repeat(48));
    let bad_ct = str_of(&bad_ct);
    let mut bad_nonce = val_of(&m);
    bad_nonce["hardware_slot"]["nonce"] = serde_json::json!("00ff");
    let bad_nonce = str_of(&bad_nonce);
    for broken in [&without_hw, &bad_ct, &bad_nonce] {
        assert_eq!(ffi_precheck(broken, DELETE), 16);
        assert_eq!(ffi_precheck(broken, DURESS), 9);
        assert_eq!(ffi_precheck(broken, PW), 0);
        // Password unlock cannot proceed on a broken v2 meta (10), and never
        // falls through to a v1 slot or opens a session.
        let (rc, h) = ffi_unlock_v2(broken, PW, Some(&H_A));
        assert_eq!(rc, 10);
        assert_eq!(h, 0);
        let (rc, h) = ffi_unlock_v2(broken, DURESS, Some(&H_A));
        assert_eq!(rc, 10);
        assert_eq!(h, 0);
        let (rc, h) = ffi_unlock(broken, PW);
        assert_eq!(rc, 10);
        assert_eq!(h, 0);
        // Recovery key still opens the same VMK.
        let (rc, h) = ffi_unlock_recovery(broken, &rk);
        assert_eq!(rc, 0);
        assert!(h > 0);
        assert_eq!(ffi_close(h), 0);
    }
    assert_eq!(cbx_session_count(), count + 1);
}

// ------------------------- 5. v1 -> v2 migration -------------------------

#[test]
fn migration_v1_to_v2_preserves_vmk_and_metadata() {
    let _g = serial();
    let (v1, old_vmk, rk) = v1_rich();
    let old_json = json_of(&v1);
    let plain: &[u8] = b"object encrypted under the pre-migration VMK";
    let (cbox, _m) = encrypt_object_bytes(&old_vmk, plain, Manifest::new("a.bin", "application/octet-stream")).unwrap();

    let mut m = v1.clone();
    m.enable_hardware(&H_A, hw_slot(2), ID_B, PW).unwrap();

    // The input meta was not touched and still unlocks as v1.
    assert_eq!(json_of(&v1), old_json);
    assert_eq!(v1.unlock(PW).unwrap().as_bytes(), old_vmk.as_bytes());
    let reparsed_old = VaultMeta::from_json(&old_json).unwrap();
    assert_eq!(reparsed_old, v1);

    // Migrated meta: schema, id, hardware slot, salt/slot rotation, fail_count.
    assert_eq!(m.schema, META_SCHEMA_V2);
    assert_eq!(m.vault_id, ID_B);
    assert_eq!(m.hardware_slot, Some(hw_slot(2)));
    assert_ne!(m.password_slot, v1.password_slot);
    assert_ne!(m.argon_salt, v1.argon_salt);
    assert_eq!(m.fail_count, 0);
    assert_eq!(m.kdf, v1.kdf);
    // Recovery / duress / delete / meta_tag are preserved byte-for-byte.
    assert_eq!(m.recovery_slot, v1.recovery_slot);
    assert_eq!(m.recovery_salt, v1.recovery_salt);
    assert_eq!(m.duress, v1.duress);
    assert_eq!(m.delete, v1.delete);
    assert_eq!(m.meta_tag, v1.meta_tag);
    // Strict + lenient parsers accept the result.
    assert_eq!(VaultMeta::from_json(&json_of(&m)).unwrap(), m);
    assert_eq!(VaultMeta::from_json_lenient(&json_of(&m)).unwrap(), m);

    // Same VMK: old objects decrypt; old password + H opens it; wrong H does not.
    let new_vmk = m.unlock_v2(PW, &H_A).unwrap();
    assert_eq!(new_vmk.as_bytes(), old_vmk.as_bytes());
    let (_m2, opened) = decrypt_object_bytes(&new_vmk, &cbox).unwrap();
    assert_eq!(opened, plain);
    expect_code(m.unlock_v2(PW, &H_B), 8);
    expect_code(m.unlock_v2("wrong password", &H_A), 8);
    // v1 APIs and the v1 KEK are now refused.
    expect_code(m.unlock(PW), 17);
    expect_code(m.change_password(PW, PW_NEW), 17);
    expect_code(m.set_duress("another duress"), 17);
    expect_code(m.set_delete("another delete"), 17);
    // Verifiers and recovery survive the migration.
    assert_eq!(m.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(m.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(m.precheck(PW).unwrap(), None);
    assert_eq!(m.unlock_with_recovery(&rk).unwrap().as_bytes(), old_vmk.as_bytes());
}

#[test]
fn migration_failures_leave_the_v1_meta_untouched() {
    let _g = serial();
    let (v1, old_vmk, _rk) = v1_rich();
    let before = json_of(&v1);
    let mut m = v1.clone();

    // Password/policy failures: wrong -> 8, duress -> 9, delete -> 16.
    expect_code(m.enable_hardware(&H_A, hw_slot(2), ID_B, "wrong password"), 8);
    assert_eq!(json_of(&m), before);
    expect_code(m.enable_hardware(&H_A, hw_slot(2), ID_B, DURESS), 9);
    assert_eq!(json_of(&m), before);
    expect_code(m.enable_hardware(&H_A, hw_slot(2), ID_B, DELETE), 16);
    assert_eq!(json_of(&m), before);

    // Structural failures: bad new id / bad hardware slot -> Meta (10).
    for bad_id in ["v-0123456789abcdef", "v2-xyz", "v2-0123456789ABCDEF", ""] {
        expect_code(m.enable_hardware(&H_A, hw_slot(2), bad_id, PW), 10);
        assert_eq!(json_of(&m), before);
    }
    let bad_slot = HardwareSlot { v: 2, ..hw_slot(2) };
    expect_code(m.enable_hardware(&H_A, bad_slot, ID_B, PW), 10);
    assert_eq!(json_of(&m), before);
    let bad_slot = HardwareSlot { nonce: hex::encode([1u8; 11]), ..hw_slot(2) };
    expect_code(m.enable_hardware(&H_A, bad_slot, ID_B, PW), 10);
    assert_eq!(json_of(&m), before);

    // Already v2 (or v2-marked) -> Meta (10), never 17.
    let (mut v2m, _, _) = v2_rich();
    let v2_before = json_of(&v2m);
    expect_code(v2m.enable_hardware(&H_A, hw_slot(2), ID_C, PW), 10);
    assert_eq!(json_of(&v2m), v2_before);
    let mut v = val_of(&v1);
    v["schema"] = serde_json::json!(1);
    v["vault_id"] = serde_json::json!(ID_A);
    let mut marked = VaultMeta::from_json_lenient(&str_of(&v)).unwrap();
    let marked_before = json_of(&marked);
    expect_code(marked.enable_hardware(&H_A, hw_slot(2), ID_B, PW), 10);
    assert_eq!(json_of(&marked), marked_before);
    assert_eq!(marked.vault_id, ID_A);
    let mut v = val_of(&v2m);
    v["schema"] = serde_json::json!(1);
    let mut marked_hw = VaultMeta::from_json_lenient(&str_of(&v)).unwrap();
    expect_code(marked_hw.enable_hardware(&H_A, hw_slot(2), ID_B, PW), 10);

    // Session binding: the v1 password must unwrap the VMK held by the handle.
    let other = Vmk::new([0x77; 32]);
    let mut bound = v1.clone();
    expect_code(bound.enable_hardware_with_session_vmk(&H_A, hw_slot(2), ID_B, PW, &other), 6);
    assert_eq!(json_of(&bound), before);
    bound.enable_hardware_with_session_vmk(&H_A, hw_slot(2), ID_B, PW, &old_vmk).unwrap();
    assert_eq!(bound.unlock_v2(PW, &H_A).unwrap().as_bytes(), old_vmk.as_bytes());
}

// ------------------------- 6. v2 set duress / delete -------------------------

#[test]
fn v2_set_duress_and_delete_use_h_for_main_password_collision() {
    let _g = serial();
    let (mut m, vmk) = v2();
    m.fail_count = 3;
    let base = m.clone();
    let base_json = json_of(&m);

    // Candidate equal to the main password would open the v2 password slot -> Policy.
    expect_code(m.set_duress_v2(PW, &H_A), 15);
    assert_eq!(json_of(&m), base_json);
    assert!(m.duress.is_none());

    m.set_duress_v2(DURESS, &H_A).unwrap();
    assert!(m.is_duress(DURESS).unwrap());
    assert!(!m.is_delete(DURESS).unwrap());
    assert!(!json_of(&m).contains(DURESS));
    assert_eq!(m.schema, META_SCHEMA_V2);
    assert_eq!(m.vault_id, base.vault_id);
    assert_eq!(m.hardware_slot, base.hardware_slot);
    assert_eq!(m.fail_count, 3); // setting verifiers never touches fail_count
    assert_eq!(m.unlock_v2(PW, &H_A).unwrap().as_bytes(), vmk.as_bytes());

    // Replacing the duress password invalidates the old one.
    m.set_duress_v2("another duress password", &H_A).unwrap();
    assert!(!m.is_duress(DURESS).unwrap());
    assert!(m.is_duress("another duress password").unwrap());
    expect_code(m.unlock("another duress password"), 17);
    assert_eq!(m.precheck("another duress password").unwrap(), Some(LockShortcut::Duress));
    assert_eq!(m.precheck(DURESS).unwrap(), None);
    m.set_duress_v2(DURESS, &H_A).unwrap();

    // Delete: main password -> Policy; existing duress -> Policy.
    expect_code(m.set_delete_v2(PW, &H_A), 15);
    expect_code(m.set_delete_v2(DURESS, &H_A), 15);
    assert!(m.delete.is_none());
    m.set_delete_v2(DELETE, &H_A).unwrap();
    assert!(m.is_delete(DELETE).unwrap());
    assert!(!m.is_duress(DELETE).unwrap());
    assert!(!json_of(&m).contains(DELETE));
    // Duress may not collide with an existing delete password.
    let before = json_of(&m);
    expect_code(m.set_duress_v2(DELETE, &H_A), 15);
    assert_eq!(json_of(&m), before);
    // Empty verifier passwords are rejected (Meta, 10) without mutation.
    expect_code(m.set_duress_v2("", &H_A), 10);
    expect_code(m.set_delete_v2("", &H_A), 10);
    assert_eq!(json_of(&m), before);
    // Wrong H means the main-password probe cannot open the slot, so an ordinary
    // candidate still works; the real H is required only for the collision check.
    // (Boundary documented in design §5.3 / §11: the controller always passes the
    // H it just unwrapped from the Keystore, never an attacker-chosen value.)
    assert_eq!(m.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(m.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(m.precheck(PW).unwrap(), None);
    expect_code(m.unlock_v2(DURESS, &H_A), 8);
    expect_code(m.unlock_v2(DELETE, &H_A), 8);
    assert_eq!(m.unlock_v2(PW, &H_A).unwrap().as_bytes(), vmk.as_bytes());

    // v2 setters refuse v1 metas with Meta (10); v1 setters refuse v2 with 17.
    let (mut v1m, _) = create_vault(PW, T).unwrap();
    expect_code(v1m.set_duress_v2(DURESS, &H_A), 10);
    expect_code(v1m.set_delete_v2(DELETE, &H_A), 10);
    expect_code(m.set_duress(DURESS), 17);
    expect_code(m.set_delete(DELETE), 17);
    // v2 setter refuses a meta whose hardware slot shape is broken.
    let mut v = val_of(&base);
    v["hardware_slot"]["v"] = serde_json::json!(2);
    let broken = VaultMeta::from_json_lenient(&str_of(&v)).unwrap();
    let mut broken = broken;
    expect_code(broken.set_duress_v2(DURESS, &H_A), 10);
    expect_code(broken.set_delete_v2(DELETE, &H_A), 10);

    // Clearing needs no H and keeps the hardware slot / id / schema.
    m.clear_duress();
    m.clear_delete();
    assert!(m.duress.is_none() && m.delete.is_none());
    assert_eq!(m.schema, META_SCHEMA_V2);
    assert_eq!(m.vault_id, base.vault_id);
    assert_eq!(m.hardware_slot, base.hardware_slot);
    assert_eq!(m.precheck(DURESS).unwrap(), None);
    assert_eq!(m.precheck(DELETE).unwrap(), None);
    assert_eq!(m.unlock_v2(PW, &H_A).unwrap().as_bytes(), vmk.as_bytes());
}

// ------------------------- 7. change password v2 -------------------------

#[test]
fn change_password_v2_matrix() {
    let _g = serial();
    let (base, vmk, rk) = v2_rich();
    let mut m = base.clone();
    let before_json = json_of(&m);
    let plain: &[u8] = b"object under the v2 VMK";
    let (cbox, _) = encrypt_object_bytes(&vmk, plain, Manifest::new("a.bin", "application/octet-stream")).unwrap();

    // Failures never mutate the meta.
    for (old, new, expected) in [
        ("wrong old password", PW_NEW, 8),
        (DURESS, PW_NEW, 9),
        (DELETE, PW_NEW, 16),
        (PW, DURESS, 15),
        (PW, DELETE, 15),
        (PW, "", 10),
    ] {
        expect_code(m.change_password_v2(old, new, &H_A), expected);
        assert_eq!(json_of(&m), before_json, "meta mutated by failed change ({expected})");
    }
    // Wrong H with the correct old password -> BadPassword, unchanged.
    expect_code(m.change_password_v2(PW, PW_NEW, &H_B), 8);
    assert_eq!(json_of(&m), before_json);

    m.change_password_v2(PW, PW_NEW, &H_A).unwrap();
    assert_eq!(m.schema, META_SCHEMA_V2);
    assert_eq!(m.vault_id, base.vault_id);
    assert_eq!(m.hardware_slot, base.hardware_slot);
    assert_eq!(m.recovery_slot, base.recovery_slot);
    assert_eq!(m.recovery_salt, base.recovery_salt);
    assert_eq!(m.duress, base.duress);
    assert_eq!(m.delete, base.delete);
    assert_eq!(m.meta_tag, base.meta_tag);
    assert_eq!(m.fail_count, base.fail_count); // change password does not reset counters
    assert_eq!(m.kdf, base.kdf);
    assert_ne!(m.password_slot, base.password_slot);
    assert_ne!(m.argon_salt, base.argon_salt);
    assert_eq!(VaultMeta::from_json(&json_of(&m)).unwrap(), m);

    // Old password is dead; new password + same H opens the same VMK and objects.
    expect_code(m.unlock_v2(PW, &H_A), 8);
    expect_code(m.unlock_v2(PW_NEW, &H_B), 8);
    let k2 = m.unlock_v2(PW_NEW, &H_A).unwrap();
    assert_eq!(k2.as_bytes(), vmk.as_bytes());
    let (_m2, opened) = decrypt_object_bytes(&k2, &cbox).unwrap();
    assert_eq!(opened, plain);
    // precheck sees the new main password as ordinary and keeps both verifiers.
    assert_eq!(m.precheck(PW_NEW).unwrap(), None);
    assert_eq!(m.precheck(PW).unwrap(), None);
    assert_eq!(m.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(m.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    // Recovery key unchanged.
    assert_eq!(m.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());

    // Session-bound FFI variant: wrong session VMK -> Corrupted (6), unchanged.
    let other = Vmk::new([0x99; 32]);
    let snap = json_of(&m);
    expect_code(m.change_password_v2_with_session_vmk(PW_NEW, PW, &H_A, &other), 6);
    assert_eq!(json_of(&m), snap);
    m.change_password_v2_with_session_vmk(PW_NEW, PW, &H_A, &vmk).unwrap();
    assert_eq!(m.unlock_v2(PW, &H_A).unwrap().as_bytes(), vmk.as_bytes());

    // v2-only API on v1 meta -> Meta; broken slot shape -> Meta, unchanged.
    let (mut v1m, _) = create_vault(PW, T).unwrap();
    expect_code(v1m.change_password_v2(PW, PW_NEW, &H_A), 10);
    let mut v = val_of(&base);
    v["hardware_slot"]["v"] = serde_json::json!(2);
    let mut broken = VaultMeta::from_json_lenient(&str_of(&v)).unwrap();
    let broken_before = json_of(&broken);
    expect_code(broken.change_password_v2(PW, PW_NEW, &H_A), 10);
    assert_eq!(json_of(&broken), broken_before);
}

// ------------------------- 8. recovery reset -------------------------

#[test]
fn reset_password_v2_matrix() {
    let _g = serial();
    let (base, vmk, rk) = v2_rich();
    let recovery_vmk = base.unlock_with_recovery(&rk).unwrap();
    assert_eq!(recovery_vmk.as_bytes(), vmk.as_bytes());
    let base_json = json_of(&base);
    let mut m = base.clone();

    // Policy: new password may not equal duress/delete; empty is rejected.
    expect_code(m.reset_password(Some((&H_B, hw_slot(3))), DURESS, Some(ID_C), &vmk), 15);
    expect_code(m.reset_password(Some((&H_B, hw_slot(3))), DELETE, Some(ID_C), &vmk), 15);
    expect_code(m.reset_password(Some((&H_B, hw_slot(3))), "", Some(ID_C), &vmk), 10);
    assert_eq!(json_of(&m), base_json);

    // Marked (v2) meta without hardware -> 17 and untouched. Never downgraded to v1.
    expect_code(m.reset_password(None, PW_NEW, None, &vmk), 17);
    expect_code(m.reset_password(None, PW_NEW, Some(ID_C), &vmk), 17);
    assert_eq!(json_of(&m), base_json);

    // H without vault id -> 17; bad id / bad slot -> 10; all untouched.
    expect_code(m.reset_password(Some((&H_B, hw_slot(3))), PW_NEW, None, &vmk), 17);
    for bad_id in ["v-0123456789abcdef", "v2-xyz", "v2-0123456789ABCDEF", ""] {
        expect_code(m.reset_password(Some((&H_B, hw_slot(3))), PW_NEW, Some(bad_id), &vmk), 10);
    }
    let bad_slot = HardwareSlot { v: 2, ..hw_slot(3) };
    expect_code(m.reset_password(Some((&H_B, bad_slot)), PW_NEW, Some(ID_C), &vmk), 10);
    assert_eq!(json_of(&m), base_json);

    // Success: new H + new hardware slot + new vault id; same VMK; recovery untouched.
    m.reset_password(Some((&H_B, hw_slot(3))), PW_NEW, Some(ID_C), &vmk).unwrap();
    assert_eq!(m.schema, META_SCHEMA_V2);
    assert_eq!(m.vault_id, ID_C);
    assert_eq!(m.hardware_slot, Some(hw_slot(3)));
    assert_ne!(m.password_slot, base.password_slot);
    assert_ne!(m.argon_salt, base.argon_salt);
    assert_eq!(m.fail_count, 0);
    assert_eq!(m.recovery_slot, base.recovery_slot);
    assert_eq!(m.recovery_salt, base.recovery_salt);
    assert_eq!(m.duress, base.duress);
    assert_eq!(m.delete, base.delete);
    assert_eq!(m.meta_tag, base.meta_tag);
    assert_eq!(m.kdf, base.kdf);
    assert_eq!(VaultMeta::from_json(&json_of(&m)).unwrap(), m);
    let k_new = m.unlock_v2(PW_NEW, &H_B).unwrap();
    assert_eq!(k_new.as_bytes(), vmk.as_bytes());
    expect_code(m.unlock_v2(PW, &H_B), 8); // old password dead
    expect_code(m.unlock_v2(PW, &H_A), 8); // old H dead
    expect_code(m.unlock_v2(PW_NEW, &H_A), 8); // new password needs the new H
    assert_eq!(m.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());
    assert_eq!(m.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(m.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(m.precheck(PW_NEW).unwrap(), None);
    expect_code(m.unlock_v2(DURESS, &H_B), 8);
    expect_code(m.unlock_v2(DELETE, &H_B), 8);

    // Reusing the existing v2 vault id (Dart's default for v2 recovery) also works.
    let mut same_id = base.clone();
    same_id.reset_password(Some((&H_B, hw_slot(5))), PW_NEW, Some(ID_A), &vmk).unwrap();
    assert_eq!(same_id.vault_id, ID_A);
    assert_eq!(same_id.unlock_v2(PW_NEW, &H_B).unwrap().as_bytes(), vmk.as_bytes());

    // Downgrade-marked schema=1 (hardware_slot still present): reset needs hardware.
    let mut v = val_of(&base);
    v["schema"] = serde_json::json!(1);
    let mut dm = VaultMeta::from_json_lenient(&str_of(&v)).unwrap();
    expect_code(dm.reset_password(None, PW_NEW, None, &vmk), 17);
    assert_eq!(dm.schema, 1);
    // With hardware it repairs back into a valid schema=2 meta.
    dm.reset_password(Some((&H_B, hw_slot(4))), PW_NEW, Some(ID_B), &vmk).unwrap();
    assert_eq!(dm.schema, META_SCHEMA_V2);
    assert_eq!(dm.vault_id, ID_B);
    assert_eq!(dm.hardware_slot, Some(hw_slot(4)));
    assert_eq!(dm.unlock_v2(PW_NEW, &H_B).unwrap().as_bytes(), vmk.as_bytes());

    // schema=1 + v2- id but no hardware_slot: still marked, still needs hardware.
    let mut v = val_of(&base);
    v["schema"] = serde_json::json!(1);
    v.as_object_mut().unwrap().remove("hardware_slot");
    let mut dm = VaultMeta::from_json_lenient(&str_of(&v)).unwrap();
    expect_code(dm.reset_password(None, PW_NEW, None, &vmk), 17);
    // schema=2 missing hardware_slot (lenient): marked, needs hardware.
    let mut v = val_of(&base);
    v.as_object_mut().unwrap().remove("hardware_slot");
    let mut dm = VaultMeta::from_json_lenient(&str_of(&v)).unwrap();
    expect_code(dm.reset_password(None, PW_NEW, None, &vmk), 17);
    // A broken slot shape is repaired by supplying a fresh slot.
    let mut v = val_of(&base);
    v["hardware_slot"]["v"] = serde_json::json!(2);
    let mut dm = VaultMeta::from_json_lenient(&str_of(&v)).unwrap();
    dm.reset_password(Some((&H_B, hw_slot(6))), PW_NEW, Some(ID_C), &vmk).unwrap();
    assert_eq!(dm.hardware_slot, Some(hw_slot(6)));
    assert_eq!(dm.unlock_v2(PW_NEW, &H_B).unwrap().as_bytes(), vmk.as_bytes());
}

#[test]
fn reset_password_v1_upgrade_and_in_place_fallback() {
    let _g = serial();
    let (v1, vmk, rk) = v1_rich();
    let before = v1.clone();

    // v1 + H + slot + new v2 id -> upgrade to v2.
    let mut up = v1.clone();
    up.reset_password(Some((&H_B, hw_slot(4))), PW_NEW, Some(ID_B), &vmk).unwrap();
    assert_eq!(up.schema, META_SCHEMA_V2);
    assert_eq!(up.vault_id, ID_B);
    assert_eq!(up.hardware_slot, Some(hw_slot(4)));
    assert_eq!(up.fail_count, 0);
    assert_eq!(up.recovery_slot, before.recovery_slot);
    assert_eq!(up.recovery_salt, before.recovery_salt);
    assert_eq!(up.duress, before.duress);
    assert_eq!(up.delete, before.delete);
    assert_eq!(up.meta_tag, before.meta_tag);
    assert_ne!(up.password_slot, before.password_slot);
    assert_ne!(up.argon_salt, before.argon_salt);
    assert_eq!(VaultMeta::from_json(&json_of(&up)).unwrap(), up);
    assert_eq!(up.unlock_v2(PW_NEW, &H_B).unwrap().as_bytes(), vmk.as_bytes());
    assert_eq!(up.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());
    expect_code(up.unlock(PW), 17);
    expect_code(up.unlock(PW_NEW), 17);
    expect_code(up.unlock_v2(PW, &H_B), 8);
    assert_eq!(up.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(up.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));

    // v1 + H but no vault id -> 17, untouched.
    let mut bad = v1.clone();
    expect_code(bad.reset_password(Some((&H_B, hw_slot(4))), PW_NEW, None, &vmk), 17);
    assert_eq!(json_of(&bad), json_of(&before));
    // v1 + H but new == duress -> 15, untouched.
    expect_code(bad.reset_password(Some((&H_B, hw_slot(4))), DURESS, Some(ID_B), &vmk), 15);
    assert_eq!(json_of(&bad), json_of(&before));

    // Pure v1 in-place fallback: no hardware, stays v1, new password works via v1 unlock.
    let mut inplace = v1.clone();
    inplace.reset_password(None, PW_NEW, None, &vmk).unwrap();
    assert_eq!(inplace.schema, META_SCHEMA_V1);
    assert_eq!(inplace.vault_id, before.vault_id);
    assert!(inplace.hardware_slot.is_none());
    assert_ne!(inplace.password_slot, before.password_slot);
    assert_ne!(inplace.argon_salt, before.argon_salt);
    assert_eq!(inplace.fail_count, 0);
    assert_eq!(inplace.recovery_slot, before.recovery_slot);
    assert_eq!(inplace.recovery_salt, before.recovery_salt);
    assert_eq!(inplace.duress, before.duress);
    assert_eq!(inplace.delete, before.delete);
    assert_eq!(inplace.meta_tag, before.meta_tag);
    assert_eq!(inplace.unlock(PW_NEW).unwrap().as_bytes(), vmk.as_bytes());
    expect_code(inplace.unlock(PW), 8);
    expect_code(inplace.unlock_v2(PW_NEW, &H_B), 10);
    assert_eq!(inplace.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());
    assert_eq!(inplace.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    assert_eq!(inplace.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert!(!json_of(&inplace).contains("hardware_slot"));
    assert_eq!(VaultMeta::from_json(&json_of(&inplace)).unwrap(), inplace);

    // Pure v1, no hardware, but a stray v2 id -> Meta (10), untouched (never silently kept/ignored).
    let mut stray = v1.clone();
    expect_code(stray.reset_password(None, PW_NEW, Some(ID_B), &vmk), 10);
    assert_eq!(json_of(&stray), json_of(&before));
    // Pure v1 + new == delete -> 15, untouched.
    expect_code(stray.reset_password(None, DELETE, None, &vmk), 15);
    assert_eq!(json_of(&stray), json_of(&before));
}

// ------------------------- 9. FFI: full v2 lifecycle -------------------------

#[test]
fn ffi_v2_full_lifecycle() {
    let _g = serial();
    assert_eq!(cbx_version(), 0x0002_0000);
    let start_count = cbx_session_count();

    // id generation through FFI
    let (rc, id_opt) = ffi_vault_id();
    assert_eq!(rc, 0);
    let id = id_opt.unwrap();
    validate_v2_vault_id(&id).unwrap();
    let (_, id2) = ffi_vault_id();
    assert_ne!(id, id2.unwrap());

    // create v2
    let slot1_json = hw_slot_json(1);
    let (rc, meta_opt, handle) = ffi_create_v2(PW, &id, &H_A, &slot1_json);
    assert_eq!(rc, 0);
    let meta = meta_opt.unwrap();
    let m = VaultMeta::from_json(&meta).unwrap();
    assert_eq!(m.schema, META_SCHEMA_V2);
    assert_eq!(m.vault_id, id);
    assert_eq!(m.hardware_slot, Some(hw_slot(1)));
    assert_eq!(m.kdf.m_kib, T.m_kib);
    assert_eq!(m.kdf.t, T.t);
    assert_eq!(m.kdf.p, T.p);
    assert!(handle > 0);
    assert_eq!(cbx_session_count(), start_count + 1);
    // create_vault_v2 never creates a recovery slot.
    assert!(m.recovery_slot.is_none());
    let (rc, h_none) = ffi_unlock_recovery(&meta, &generate_recovery_key().unwrap());
    assert_eq!(rc, 8);
    assert_eq!(h_none, 0);

    // unlock_v2 verdicts and handle/out-parameter behaviour
    let (rc, h_ok) = ffi_unlock_v2(&meta, PW, Some(&H_A));
    assert_eq!(rc, 0);
    assert!(h_ok > 0);
    assert_eq!(cbx_session_count(), start_count + 2);
    for (pw, hw, expected) in [
        ("wrong password", &H_A[..], 8),
        (PW, &H_B[..], 8),
        ("wrong password", &H_B[..], 8),
    ] {
        let (rc, h) = ffi_unlock_v2(&meta, pw, Some(hw));
        assert_eq!(rc, expected);
        assert_eq!(h, 0);
    }
    let h31 = [0u8; 31];
    let h33 = [0u8; 33];
    for bad in [&h31[..], &h33[..]] {
        let (rc, h) = ffi_unlock_v2(&meta, PW, Some(bad));
        assert_eq!(rc, 17);
        assert_eq!(h, 0);
    }
    let (rc, h) = ffi_unlock_v2(&meta, PW, None);
    assert_eq!(rc, 17);
    assert_eq!(h, 0);
    assert_eq!(cbx_session_count(), start_count + 2);

    // v1-only FFI on a v2 meta -> 17, never an alternate v1 probe.
    let (rc, h) = ffi_unlock(&meta, PW);
    assert_eq!(rc, 17);
    assert_eq!(h, 0);
    let (rc, h) = ffi_unlock(&meta, DURESS);
    assert_eq!(rc, 17);
    assert_eq!(h, 0);

    // add recovery slot through the old FFI (lenient, v2-aware) + recovery unlock
    let rk = generate_recovery_key().unwrap();
    let (rc, meta2_opt) = ffi_add_recovery(h_ok, &meta, &rk);
    assert_eq!(rc, 0);
    let meta2 = meta2_opt.unwrap();
    let m2 = VaultMeta::from_json(&meta2).unwrap();
    assert!(m2.recovery_slot.is_some());
    assert_eq!(m2.hardware_slot, Some(hw_slot(1)));
    assert_eq!(m2.vault_id, id);
    let (rc, h_rec) = ffi_unlock_recovery(&meta2, &rk);
    assert_eq!(rc, 0);
    assert!(h_rec > 0);

    // v1-only write APIs on v2 -> 17, no output.
    let (rc, out) = ffi_set_duress_v1(&meta2, DURESS);
    assert_eq!(rc, 17);
    assert!(out.is_none());
    let (rc, out) = ffi_set_delete_v1(&meta2, DELETE);
    assert_eq!(rc, 17);
    assert!(out.is_none());
    let (rc, out) = ffi_change_password_v1(h_ok, &meta2, PW, PW_NEW);
    assert_eq!(rc, 17);
    assert!(out.is_none());

    // v2 set duress / delete through FFI
    let (rc, out) = ffi_set_duress_v2(&meta2, &h31, DURESS);
    assert_eq!(rc, 17);
    assert!(out.is_none());
    let (rc, out) = ffi_set_duress_v2(&meta2, &H_A, PW);
    assert_eq!(rc, 15);
    assert!(out.is_none());
    let (rc, meta3_opt) = ffi_set_duress_v2(&meta2, &H_A, DURESS);
    assert_eq!(rc, 0);
    let meta3 = meta3_opt.unwrap();
    let m3 = VaultMeta::from_json(&meta3).unwrap();
    assert!(m3.is_duress(DURESS).unwrap());
    assert_eq!(m3.hardware_slot, Some(hw_slot(1)));
    assert_eq!(m3.password_slot, m2.password_slot);
    let (rc, out) = ffi_set_delete_v2(&meta3, &H_A, PW);
    assert_eq!(rc, 15);
    assert!(out.is_none());
    let (rc, out) = ffi_set_delete_v2(&meta3, &H_A, DURESS);
    assert_eq!(rc, 15);
    assert!(out.is_none());
    let (rc, meta4_opt) = ffi_set_delete_v2(&meta3, &H_A, DELETE);
    assert_eq!(rc, 0);
    let meta4 = meta4_opt.unwrap();
    let m4 = VaultMeta::from_json(&meta4).unwrap();
    assert!(m4.is_delete(DELETE).unwrap());
    assert_eq!(m4.hardware_slot, Some(hw_slot(1)));
    let (rc, out) = ffi_set_duress_v2(&meta4, &H_A, DELETE);
    assert_eq!(rc, 15);
    assert!(out.is_none());

    // precheck codes; neither precheck nor short-circuited attempts create sessions
    let count_before_checks = cbx_session_count();
    assert_eq!(ffi_precheck(&meta4, DELETE), 16);
    assert_eq!(ffi_precheck(&meta4, DURESS), 9);
    assert_eq!(ffi_precheck(&meta4, PW), 0);
    assert_eq!(ffi_precheck(&meta4, "nope"), 0);
    for pw in [DURESS, DELETE] {
        let (rc, h) = ffi_unlock_v2(&meta4, pw, Some(&H_A));
        assert_eq!(rc, 8);
        assert_eq!(h, 0);
        let (rc, h) = ffi_unlock(&meta4, pw);
        assert_eq!(rc, 17);
        assert_eq!(h, 0);
    }
    assert_eq!(cbx_session_count(), count_before_checks);

    // v2 FFI on a v1 meta -> Meta (10), structural and not 17.
    let (rc, v1_meta_opt, h_v1) = ffi_create_v1(PW);
    assert_eq!(rc, 0);
    let v1_meta = v1_meta_opt.unwrap();
    let (rc, h) = ffi_unlock_v2(&v1_meta, PW, Some(&H_A));
    assert_eq!(rc, 10);
    assert_eq!(h, 0);
    let (rc, out) = ffi_set_duress_v2(&v1_meta, &H_A, DURESS);
    assert_eq!(rc, 10);
    assert!(out.is_none());
    let (rc, out) = ffi_set_delete_v2(&v1_meta, &H_A, DELETE);
    assert_eq!(rc, 10);
    assert!(out.is_none());
    let (rc, out) = ffi_change_password_v2(h_v1, &v1_meta, &H_A, PW, PW_NEW);
    assert_eq!(rc, 10);
    assert!(out.is_none());

    // change password v2 through FFI
    let (rc, out) = ffi_change_password_v2(h_ok, &meta4, &H_A, "wrong old", PW_NEW);
    assert_eq!(rc, 8);
    assert!(out.is_none());
    let (rc, out) = ffi_change_password_v2(h_ok, &meta4, &H_A, DURESS, PW_NEW);
    assert_eq!(rc, 9);
    assert!(out.is_none());
    let (rc, out) = ffi_change_password_v2(h_ok, &meta4, &H_A, DELETE, PW_NEW);
    assert_eq!(rc, 16);
    assert!(out.is_none());
    let (rc, out) = ffi_change_password_v2(h_ok, &meta4, &H_A, PW, DURESS);
    assert_eq!(rc, 15);
    assert!(out.is_none());
    let (rc, out) = ffi_change_password_v2(h_ok, &meta4, &H_A, PW, DELETE);
    assert_eq!(rc, 15);
    assert!(out.is_none());
    let (rc, out) = ffi_change_password_v2(h_ok, &meta4, &H_B, PW, PW_NEW);
    assert_eq!(rc, 8);
    assert!(out.is_none());
    let (rc, out) = ffi_change_password_v2(h_ok, &meta4, &h31, PW, PW_NEW);
    assert_eq!(rc, 17);
    assert!(out.is_none());
    let (rc, out) = ffi_change_password_v2(0, &meta4, &H_A, PW, PW_NEW);
    assert_eq!(rc, 13);
    assert!(out.is_none());
    let (rc, meta5_opt) = ffi_change_password_v2(h_ok, &meta4, &H_A, PW, PW_NEW);
    assert_eq!(rc, 0);
    let meta5 = meta5_opt.unwrap();
    let m5 = VaultMeta::from_json(&meta5).unwrap();
    assert_eq!(m5.schema, META_SCHEMA_V2);
    assert_eq!(m5.vault_id, id);
    assert_eq!(m5.hardware_slot, Some(hw_slot(1)));
    assert_eq!(m5.recovery_slot, m4.recovery_slot);
    assert_eq!(m5.duress, m4.duress);
    assert_eq!(m5.delete, m4.delete);
    assert_ne!(m5.password_slot, m4.password_slot);
    let (rc, h_old_pw) = ffi_unlock_v2(&meta5, PW, Some(&H_A));
    assert_eq!(rc, 8);
    assert_eq!(h_old_pw, 0);
    let (rc, h_new_pw) = ffi_unlock_v2(&meta5, PW_NEW, Some(&H_A));
    assert_eq!(rc, 0);
    assert!(h_new_pw > 0);
    assert_eq!(ffi_precheck(&meta5, DURESS), 9);
    assert_eq!(ffi_precheck(&meta5, DELETE), 16);
    let (rc, h_rec_after) = ffi_unlock_recovery(&meta5, &rk);
    assert_eq!(rc, 0);
    assert!(h_rec_after > 0);
    // The old password is dead for change_password_v2 too.
    let (rc, out) = ffi_change_password_v2(h_ok, &meta5, &H_A, PW, PW);
    assert_eq!(rc, 8);
    assert!(out.is_none());

    // cleanup: every handle we opened is closed again
    for h in [handle, h_ok, h_rec, h_new_pw, h_rec_after, h_v1] {
        assert_eq!(ffi_close(h), 0);
    }
    assert_eq!(cbx_session_count(), start_count);
}

// ------------------------- 10. FFI: migration + reset -------------------------

#[test]
fn ffi_migration_and_reset_paths() {
    let _g = serial();
    let start_count = cbx_session_count();

    // --- v1 create + recovery + duress/delete through the old FFI ---
    let (rc, v1_meta_opt, h_v1) = ffi_create_v1(PW);
    assert_eq!(rc, 0);
    let v1_meta = v1_meta_opt.unwrap();
    let rk = generate_recovery_key().unwrap();
    let (rc, v1_meta_r_opt) = ffi_add_recovery(h_v1, &v1_meta, &rk);
    assert_eq!(rc, 0);
    let v1_meta_r = v1_meta_r_opt.unwrap();
    let (rc, v1_dur_opt) = ffi_set_duress_v1(&v1_meta_r, DURESS);
    assert_eq!(rc, 0);
    let v1_dur = v1_dur_opt.unwrap();
    let (rc, v1_del_opt) = ffi_set_delete_v1(&v1_dur, DELETE);
    assert_eq!(rc, 0);
    let v1_del = v1_del_opt.unwrap();
    assert_eq!(VaultMeta::from_json(&v1_del).unwrap().schema, META_SCHEMA_V1);
    let old_v1 = VaultMeta::from_json(&v1_del).unwrap();

    // --- migration via FFI ---
    let (rc, mig_id_opt) = ffi_vault_id();
    assert_eq!(rc, 0);
    let mig_id = mig_id_opt.unwrap();
    let slot2_json = hw_slot_json(2);
    let (rc, out) = ffi_enable_hardware(h_v1, &v1_del, "wrong password", &mig_id, &H_A, &slot2_json);
    assert_eq!(rc, 8);
    assert!(out.is_none());
    let (rc, out) = ffi_enable_hardware(h_v1, &v1_del, DURESS, &mig_id, &H_A, &slot2_json);
    assert_eq!(rc, 9);
    assert!(out.is_none());
    let (rc, out) = ffi_enable_hardware(h_v1, &v1_del, DELETE, &mig_id, &H_A, &slot2_json);
    assert_eq!(rc, 16);
    assert!(out.is_none());
    let (rc, out) = ffi_enable_hardware(h_v1, &v1_del, PW, "v-0123456789abcdef", &H_A, &slot2_json);
    assert_eq!(rc, 10);
    assert!(out.is_none());
    let (rc, out) = ffi_enable_hardware(h_v1, &v1_del, PW, &mig_id, &H_A, "not-json");
    assert_eq!(rc, 10);
    assert!(out.is_none());
    // A handle from a different vault (same password, different VMK) -> Corrupted (6).
    let (rc, _, h_other) = ffi_create_v1(PW);
    assert_eq!(rc, 0);
    let (rc, out) = ffi_enable_hardware(h_other, &v1_del, PW, &mig_id, &H_A, &slot2_json);
    assert_eq!(rc, 6);
    assert!(out.is_none());
    assert_eq!(ffi_close(h_other), 0);
    // Success.
    let (rc, meta2_opt) = ffi_enable_hardware(h_v1, &v1_del, PW, &mig_id, &H_A, &slot2_json);
    assert_eq!(rc, 0);
    let meta2 = meta2_opt.unwrap();
    let m2 = VaultMeta::from_json(&meta2).unwrap();
    assert_eq!(m2.schema, META_SCHEMA_V2);
    assert_eq!(m2.vault_id, mig_id);
    assert_eq!(m2.hardware_slot, Some(hw_slot(2)));
    assert_eq!(m2.fail_count, 0);
    assert_eq!(m2.recovery_slot, old_v1.recovery_slot);
    assert_eq!(m2.recovery_salt, old_v1.recovery_salt);
    assert_eq!(m2.duress, old_v1.duress);
    assert_eq!(m2.delete, old_v1.delete);
    assert_ne!(m2.password_slot, old_v1.password_slot);
    assert_ne!(m2.argon_salt, old_v1.argon_salt);
    // The input meta JSON was not edited in place: it still unlocks as v1.
    let (rc, h_old) = ffi_unlock(&v1_del, PW);
    assert_eq!(rc, 0);
    assert!(h_old > 0);
    assert_eq!(ffi_close(h_old), 0);
    // Migrated meta: v1 API -> 17; v2 unlock -> 0; precheck still 9/16.
    let (rc, h_bad) = ffi_unlock(&meta2, PW);
    assert_eq!(rc, 17);
    assert_eq!(h_bad, 0);
    let (rc, h_v2) = ffi_unlock_v2(&meta2, PW, Some(&H_A));
    assert_eq!(rc, 0);
    assert!(h_v2 > 0);
    assert_eq!(ffi_precheck(&meta2, DURESS), 9);
    assert_eq!(ffi_precheck(&meta2, DELETE), 16);
    // enable_hardware on an already-v2 meta -> Meta (10).
    let (rc, out) = ffi_enable_hardware(h_v2, &meta2, PW, &mig_id, &H_A, &slot2_json);
    assert_eq!(rc, 10);
    assert!(out.is_none());
    // change_password_v2 with a cross-vault handle -> 6.
    let (rc, _, h_other2) = ffi_create_v1(PW);
    assert_eq!(rc, 0);
    let (rc, out) = ffi_change_password_v2(h_other2, &meta2, &H_A, PW, PW_NEW);
    assert_eq!(rc, 6);
    assert!(out.is_none());
    assert_eq!(ffi_close(h_other2), 0);

    // --- recovery reset on the v2 meta (reuse the existing v2 id) ---
    let (rc, h_rec) = ffi_unlock_recovery(&meta2, &rk);
    assert_eq!(rc, 0);
    assert!(h_rec > 0);
    let slot3_json = hw_slot_json(3);
    // optional args / policy errors: no output and no mutation
    let (rc, out) = ffi_reset_password(h_rec, &meta2, PW_NEW, None, None, None);
    assert_eq!(rc, 17);
    assert!(out.is_none());
    let (rc, out) = ffi_reset_password(h_rec, &meta2, PW_NEW, Some(&H_B), Some(&slot3_json), None);
    assert_eq!(rc, 17);
    assert!(out.is_none());
    let (rc, out) = ffi_reset_password(h_rec, &meta2, PW_NEW, Some(&H_B), None, Some(&mig_id));
    assert_eq!(rc, 10);
    assert!(out.is_none());
    let (rc, out) = ffi_reset_password(h_rec, &meta2, PW_NEW, None, Some(&slot3_json), Some(&mig_id));
    assert_eq!(rc, 17);
    assert!(out.is_none());
    let (rc, out) = ffi_reset_password(h_rec, &meta2, DURESS, Some(&H_B), Some(&slot3_json), Some(&mig_id));
    assert_eq!(rc, 15);
    assert!(out.is_none());
    let (rc, out) = ffi_reset_password(h_rec, &meta2, DELETE, Some(&H_B), Some(&slot3_json), Some(&mig_id));
    assert_eq!(rc, 15);
    assert!(out.is_none());
    let (rc, out) = ffi_reset_password(h_rec, &meta2, PW_NEW, Some(&H_B), Some(&slot3_json), Some("v-0123456789abcdef"));
    assert_eq!(rc, 10);
    assert!(out.is_none());
    // bad handle -> 13 (all optional args valid)
    let (rc, out) = ffi_reset_password(0, &meta2, PW_NEW, Some(&H_B), Some(&slot3_json), Some(&mig_id));
    assert_eq!(rc, 13);
    assert!(out.is_none());
    // success
    let (rc, reset_meta_opt) = ffi_reset_password(h_rec, &meta2, PW_NEW, Some(&H_B), Some(&slot3_json), Some(&mig_id));
    assert_eq!(rc, 0);
    let reset_meta = reset_meta_opt.unwrap();
    let rm = VaultMeta::from_json(&reset_meta).unwrap();
    assert_eq!(rm.schema, META_SCHEMA_V2);
    assert_eq!(rm.vault_id, mig_id);
    assert_eq!(rm.hardware_slot, Some(hw_slot(3)));
    assert_eq!(rm.fail_count, 0);
    assert_eq!(rm.recovery_slot, m2.recovery_slot);
    assert_eq!(rm.recovery_salt, m2.recovery_salt);
    assert_eq!(rm.duress, m2.duress);
    assert_eq!(rm.delete, m2.delete);
    assert_ne!(rm.password_slot, m2.password_slot);
    let (rc, h_new) = ffi_unlock_v2(&reset_meta, PW_NEW, Some(&H_B));
    assert_eq!(rc, 0);
    assert!(h_new > 0);
    let (rc, h_bad) = ffi_unlock_v2(&reset_meta, PW, Some(&H_B));
    assert_eq!(rc, 8);
    assert_eq!(h_bad, 0);
    let (rc, h_bad) = ffi_unlock_v2(&reset_meta, PW_NEW, Some(&H_A));
    assert_eq!(rc, 8);
    assert_eq!(h_bad, 0);
    let (rc, h_rec2) = ffi_unlock_recovery(&reset_meta, &rk);
    assert_eq!(rc, 0);
    assert!(h_rec2 > 0);
    assert_eq!(ffi_precheck(&reset_meta, DURESS), 9);
    assert_eq!(ffi_precheck(&reset_meta, DELETE), 16);

    // --- pure v1 via FFI: no H -> in-place v1 reset; with H -> v2 upgrade ---
    let (rc, v1b_opt, h_v1b) = ffi_create_v1(PW);
    assert_eq!(rc, 0);
    let v1b = v1b_opt.unwrap();
    let rk2 = generate_recovery_key().unwrap();
    let (rc, v1b_r_opt) = ffi_add_recovery(h_v1b, &v1b, &rk2);
    assert_eq!(rc, 0);
    let v1b_r = v1b_r_opt.unwrap();
    let old_v1b = VaultMeta::from_json(&v1b_r).unwrap();
    let (rc, h_r2) = ffi_unlock_recovery(&v1b_r, &rk2);
    assert_eq!(rc, 0);
    assert!(h_r2 > 0);
    // stray v2 id without H on pure v1 -> Meta (10), untouched
    let (rc, out) = ffi_reset_password(h_r2, &v1b_r, PW_NEW, None, None, Some(&mig_id));
    assert_eq!(rc, 10);
    assert!(out.is_none());
    // in-place v1 reset without H
    let (rc, inplace_opt) = ffi_reset_password(h_r2, &v1b_r, PW_NEW, None, None, None);
    assert_eq!(rc, 0);
    let inplace = inplace_opt.unwrap();
    let im = VaultMeta::from_json(&inplace).unwrap();
    assert_eq!(im.schema, META_SCHEMA_V1);
    assert!(im.hardware_slot.is_none());
    assert_eq!(im.vault_id, old_v1b.vault_id);
    assert_eq!(im.fail_count, 0);
    assert_eq!(im.recovery_slot, old_v1b.recovery_slot);
    assert_eq!(im.recovery_salt, old_v1b.recovery_salt);
    assert_eq!(im.duress, None);
    assert_eq!(im.delete, None);
    let (rc, h_in) = ffi_unlock(&inplace, PW_NEW);
    assert_eq!(rc, 0);
    assert!(h_in > 0);
    let (rc, h_bad) = ffi_unlock(&inplace, PW);
    assert_eq!(rc, 8);
    assert_eq!(h_bad, 0);
    // v1 + H/slot/new v2 id -> upgrade to v2
    let (rc, upgraded_opt) = ffi_reset_password(h_r2, &v1b_r, PW_NEW, Some(&H_B), Some(&slot3_json), Some(&mig_id));
    assert_eq!(rc, 0);
    let upgraded = upgraded_opt.unwrap();
    let up = VaultMeta::from_json(&upgraded).unwrap();
    assert_eq!(up.schema, META_SCHEMA_V2);
    assert_eq!(up.vault_id, mig_id);
    assert_eq!(up.hardware_slot, Some(hw_slot(3)));
    assert_eq!(up.fail_count, 0);
    let (rc, h_up) = ffi_unlock_v2(&upgraded, PW_NEW, Some(&H_B));
    assert_eq!(rc, 0);
    assert!(h_up > 0);
    let (rc, h_up_rec) = ffi_unlock_recovery(&upgraded, &rk2);
    assert_eq!(rc, 0);
    assert!(h_up_rec > 0);
    let (rc, h_bad) = ffi_unlock(&upgraded, PW_NEW);
    assert_eq!(rc, 17);
    assert_eq!(h_bad, 0);

    for h in [h_v1, h_v2, h_rec, h_new, h_rec2, h_v1b, h_r2, h_in, h_up, h_up_rec] {
        assert_eq!(ffi_close(h), 0);
    }
    assert_eq!(cbx_session_count(), start_count);
}

// ------------------------- 11. FFI: lenient maintenance paths for v2 -------------------------

#[test]
fn ffi_v2_maintenance_uses_lenient_parser() {
    let _g = serial();
    let (m, _vmk, rk) = v2_rich();
    let meta = json_of(&m);
    let (rc, handle) = ffi_unlock_v2(&meta, PW, Some(&H_A));
    assert_eq!(rc, 0);
    assert!(handle > 0);

    // (1) hardware_slot removed from a schema=2 meta
    let mut v = val_of(&m);
    v.as_object_mut().unwrap().remove("hardware_slot");
    let no_hw = str_of(&v);
    expect_code(VaultMeta::from_json(&no_hw), 10);
    assert_eq!(ffi_precheck(&no_hw, DELETE), 16);
    assert_eq!(ffi_precheck(&no_hw, DURESS), 9);
    assert_eq!(ffi_precheck(&no_hw, PW), 0);
    let (rc, h_rec) = ffi_unlock_recovery(&no_hw, &rk);
    assert_eq!(rc, 0);
    assert!(h_rec > 0);
    assert_eq!(ffi_close(h_rec), 0);
    // add_recovery / clear_duress / clear_delete keep working (lenient parse)
    let rk2 = generate_recovery_key().unwrap();
    let (rc, added_opt) = ffi_add_recovery(handle, &no_hw, &rk2);
    assert_eq!(rc, 0);
    let added = added_opt.unwrap();
    let a = VaultMeta::from_json_lenient(&added).unwrap();
    assert_eq!(a.schema, META_SCHEMA_V2);
    assert!(a.hardware_slot.is_none());
    assert!(a.recovery_slot.is_some());
    assert_eq!(a.vault_id, ID_A);
    assert_eq!(a.duress, m.duress);
    assert_eq!(a.delete, m.delete);
    assert_eq!(ffi_precheck(&added, DELETE), 16);
    let (rc, new_rec) = ffi_unlock_recovery(&added, &rk2);
    assert_eq!(rc, 0);
    assert!(new_rec > 0);
    let (rc, cleared_opt) = ffi_clear_duress(&added);
    assert_eq!(rc, 0);
    let cleared = cleared_opt.unwrap();
    assert_eq!(ffi_precheck(&cleared, DURESS), 0);
    assert_eq!(ffi_precheck(&cleared, DELETE), 16);
    let (rc, cleared2_opt) = ffi_clear_delete(&cleared);
    assert_eq!(rc, 0);
    let cleared2 = cleared2_opt.unwrap();
    assert_eq!(ffi_precheck(&cleared2, DELETE), 0);
    let c = VaultMeta::from_json_lenient(&cleared2).unwrap();
    assert_eq!(c.schema, META_SCHEMA_V2);
    assert_eq!(c.vault_id, ID_A);
    assert!(c.hardware_slot.is_none());
    assert_eq!(c.recovery_slot, a.recovery_slot);
    assert_eq!(c.recovery_salt, a.recovery_salt);
    assert_eq!(c.duress, None);
    assert_eq!(c.delete, None);

    // (2) hardware_slot with a corrupt hex string
    let mut v = val_of(&m);
    v["hardware_slot"]["ct"] = serde_json::json!("zz".repeat(48));
    let bad_ct = str_of(&v);
    expect_code(VaultMeta::from_json(&bad_ct), 10);
    assert_eq!(ffi_precheck(&bad_ct, DELETE), 16);
    assert_eq!(ffi_precheck(&bad_ct, DURESS), 9);
    let (rc, h) = ffi_unlock_v2(&bad_ct, PW, Some(&H_A));
    assert_eq!(rc, 10);
    assert_eq!(h, 0);
    let (rc, h_bad_rec) = ffi_unlock_recovery(&bad_ct, &rk);
    assert_eq!(rc, 0);
    assert!(h_bad_rec > 0);
    // clear_delete on the broken meta preserves the (shape-broken) hardware slot.
    let (rc, cleared3_opt) = ffi_clear_delete(&bad_ct);
    assert_eq!(rc, 0);
    let c3 = VaultMeta::from_json_lenient(&cleared3_opt.unwrap()).unwrap();
    assert_eq!(c3.hardware_slot.as_ref().unwrap().ct, "zz".repeat(48));
    assert_eq!(c3.delete, None);
    assert_eq!(c3.duress, m.duress);
    assert_eq!(ffi_close(h_bad_rec), 0);
    assert_eq!(ffi_close(handle), 0);
    assert_eq!(ffi_close(new_rec), 0);
}

// ------------------------- 12. FFI: NULL pointers / argument validation -------------------------

#[test]
fn ffi_null_pointer_and_argument_validation() {
    let _g = serial();
    let (m, v2k, rk) = v2_rich();
    let meta = json_of(&m);
    let (mut v1m, v1k) = create_vault(PW, T).unwrap();
    let v1_json = json_of(&v1m);
    let slot_json = hw_slot_json(1);
    let h31 = [0u8; 31];
    let h33 = [0u8; 33];
    let pass = PW.as_bytes();
    let idb = ID_A.as_bytes();
    let sb = slot_json.as_bytes();
    let nullp: *const u8 = std::ptr::null();
    let mut out_ptr: *mut u8 = std::ptr::null_mut();
    let mut out_len = 0usize;
    let mut out_h = 0u64;

    // cbx_vault_id_generate
    assert_eq!(unsafe { cbx_vault_id_generate(std::ptr::null_mut(), &mut out_len) }, 4);
    assert_eq!(unsafe { cbx_vault_id_generate(&mut out_ptr, std::ptr::null_mut()) }, 4);
    assert!(out_ptr.is_null() && out_len == 0);

    // cbx_create_vault_v2: missing required pointer -> 4; missing/bad H -> 17.
    let mp = &mut out_ptr as *mut *mut u8;
    let ml = &mut out_len as *mut usize;
    let oh = &mut out_h as *mut u64;
    let hb = H_A.as_ptr();
    unsafe {
        assert_eq!(raw_create_v2(nullp, 0, idb.as_ptr(), idb.len(), hb, 32, sb.as_ptr(), sb.len(), mp, ml, oh), 4);
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), nullp, 0, hb, 32, sb.as_ptr(), sb.len(), mp, ml, oh), 4);
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), idb.as_ptr(), idb.len(), hb, 32, nullp, 0, mp, ml, oh), 4);
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), idb.as_ptr(), idb.len(), hb, 32, sb.as_ptr(), sb.len(), std::ptr::null_mut(), ml, oh), 4);
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), idb.as_ptr(), idb.len(), hb, 32, sb.as_ptr(), sb.len(), mp, std::ptr::null_mut(), oh), 4);
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), idb.as_ptr(), idb.len(), hb, 32, sb.as_ptr(), sb.len(), mp, ml, std::ptr::null_mut()), 4);
        // missing / wrong-length hardware secret -> 17 (never a panic, never output)
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), idb.as_ptr(), idb.len(), nullp, 0, sb.as_ptr(), sb.len(), mp, ml, oh), 17);
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), idb.as_ptr(), idb.len(), h31.as_ptr(), 31, sb.as_ptr(), sb.len(), mp, ml, oh), 17);
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), idb.as_ptr(), idb.len(), h33.as_ptr(), 33, sb.as_ptr(), sb.len(), mp, ml, oh), 17);
        // invalid vault id / bad hardware slot JSON / empty password / bad KDF -> 10 / 10 / 10 / 3
        let bad_id = b"v-0123456789abcdef";
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), bad_id.as_ptr(), bad_id.len(), hb, 32, sb.as_ptr(), sb.len(), mp, ml, oh), 10);
        let bad_slot = b"not-json";
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), idb.as_ptr(), idb.len(), hb, 32, bad_slot.as_ptr(), bad_slot.len(), mp, ml, oh), 10);
        let v2slot = b"{\"v\":2,\"nonce\":\"000000000000000000000000\",\"ct\":\"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000\"}";
        assert_eq!(raw_create_v2(pass.as_ptr(), pass.len(), idb.as_ptr(), idb.len(), hb, 32, v2slot.as_ptr(), v2slot.len(), mp, ml, oh), 10);
        assert_eq!(raw_create_v2(pass.as_ptr(), 0, idb.as_ptr(), idb.len(), hb, 32, sb.as_ptr(), sb.len(), mp, ml, oh), 10);
        assert_eq!(cbx_create_vault_v2(pass.as_ptr(), pass.len(), 0, 0, 0, idb.as_ptr(), idb.len(), hb, 32, sb.as_ptr(), sb.len(), mp, ml, oh), 3);
    }
    assert!(out_ptr.is_null() && out_len == 0 && out_h == 0);

    // cbx_unlock_v2
    unsafe {
        assert_eq!(cbx_unlock_v2(nullp, 0, pass.as_ptr(), pass.len(), hb, 32, oh), 4);
        assert_eq!(cbx_unlock_v2(meta.as_ptr(), meta.len(), nullp, 0, hb, 32, oh), 4);
        assert_eq!(cbx_unlock_v2(meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), hb, 32, std::ptr::null_mut()), 4);
    }
    let (rc, h) = ffi_unlock_v2(&meta, PW, None);
    assert_eq!(rc, 17);
    assert_eq!(h, 0);
    assert_eq!(ffi_unlock_v2(&meta, PW, Some(&h31)).0, 17);
    assert_eq!(ffi_unlock_v2(&meta, PW, Some(&h33)).0, 17);
    assert_eq!(ffi_unlock_v2(&v1_json, PW, Some(&H_A)).0, 10);
    assert_eq!(ffi_unlock_v2("not json", PW, Some(&H_A)).0, 10);
    let empty = "";
    assert_eq!(ffi_unlock_v2(empty, PW, Some(&H_A)).0, 10);
    assert_eq!(out_h, 0);

    // cbx_meta_precheck_password
    unsafe {
        assert_eq!(cbx_meta_precheck_password(nullp, 0, pass.as_ptr(), pass.len()), 4);
        assert_eq!(cbx_meta_precheck_password(meta.as_ptr(), meta.len(), nullp, 0), 4);
        assert_eq!(cbx_meta_precheck_password(empty.as_ptr(), 0, pass.as_ptr(), pass.len()), 10);
        assert_eq!(cbx_meta_precheck_password(pass.as_ptr(), pass.len(), empty.as_ptr(), 0), 10);
    }
    assert_eq!(ffi_precheck(&meta, PW), 0);
    assert_eq!(ffi_precheck(&meta, DURESS), 9);
    assert_eq!(ffi_precheck(&meta, DELETE), 16);

    // cbx_meta_enable_hardware: NULL required args -> 4; NULL / short H -> 17.
    let v1h = session::open(v1k);
    let v2h = session::open(v2k);
    let idb2 = ID_B.as_bytes();
    unsafe {
        assert_eq!(raw_enable(v1h, nullp, 0, pass.as_ptr(), pass.len(), idb2.as_ptr(), idb2.len(), hb, 32, sb.as_ptr(), sb.len(), mp, ml), 4);
        assert_eq!(raw_enable(v1h, v1_json.as_ptr(), v1_json.len(), nullp, 0, idb2.as_ptr(), idb2.len(), hb, 32, sb.as_ptr(), sb.len(), mp, ml), 4);
        assert_eq!(raw_enable(v1h, v1_json.as_ptr(), v1_json.len(), pass.as_ptr(), pass.len(), nullp, 0, hb, 32, sb.as_ptr(), sb.len(), mp, ml), 4);
        assert_eq!(raw_enable(v1h, v1_json.as_ptr(), v1_json.len(), pass.as_ptr(), pass.len(), idb2.as_ptr(), idb2.len(), hb, 32, nullp, 0, mp, ml), 4);
        assert_eq!(raw_enable(v1h, v1_json.as_ptr(), v1_json.len(), pass.as_ptr(), pass.len(), idb2.as_ptr(), idb2.len(), hb, 32, sb.as_ptr(), sb.len(), std::ptr::null_mut(), ml), 4);
        assert_eq!(raw_enable(v1h, v1_json.as_ptr(), v1_json.len(), pass.as_ptr(), pass.len(), idb2.as_ptr(), idb2.len(), hb, 32, sb.as_ptr(), sb.len(), mp, std::ptr::null_mut()), 4);
        assert_eq!(raw_enable(v1h, v1_json.as_ptr(), v1_json.len(), pass.as_ptr(), pass.len(), idb2.as_ptr(), idb2.len(), nullp, 0, sb.as_ptr(), sb.len(), mp, ml), 17);
        assert_eq!(raw_enable(v1h, v1_json.as_ptr(), v1_json.len(), pass.as_ptr(), pass.len(), idb2.as_ptr(), idb2.len(), h31.as_ptr(), 31, sb.as_ptr(), sb.len(), mp, ml), 17);
        // invalid handle -> 13; already-v2 meta -> 10
        assert_eq!(raw_enable(0, v1_json.as_ptr(), v1_json.len(), pass.as_ptr(), pass.len(), idb2.as_ptr(), idb2.len(), hb, 32, sb.as_ptr(), sb.len(), mp, ml), 13);
        assert_eq!(raw_enable(v2h, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), idb2.as_ptr(), idb2.len(), hb, 32, sb.as_ptr(), sb.len(), mp, ml), 10);
        // success via the raw entry point
        let mut p: *mut u8 = std::ptr::null_mut();
        let mut l = 0usize;
        let rc = raw_enable(v1h, v1_json.as_ptr(), v1_json.len(), pass.as_ptr(), pass.len(), idb2.as_ptr(), idb2.len(), hb, 32, sb.as_ptr(), sb.len(), &mut p, &mut l);
        assert_eq!(rc, 0);
        let new_meta = String::from_utf8(take_buf(p, l)).unwrap();
        let parsed = VaultMeta::from_json_lenient(&new_meta).unwrap();
        assert_eq!(parsed.schema, META_SCHEMA_V2);
        assert_eq!(parsed.vault_id, ID_B);
    }
    assert!(out_ptr.is_null() && out_len == 0);

    // cbx_meta_change_password_v2
    unsafe {
        assert_eq!(raw_change_v2(v2h, nullp, 0, hb, 32, pass.as_ptr(), pass.len(), pass.as_ptr(), pass.len(), mp, ml), 4);
        assert_eq!(raw_change_v2(v2h, meta.as_ptr(), meta.len(), hb, 32, nullp, 0, pass.as_ptr(), pass.len(), mp, ml), 4);
        assert_eq!(raw_change_v2(v2h, meta.as_ptr(), meta.len(), hb, 32, pass.as_ptr(), pass.len(), nullp, 0, mp, ml), 4);
        assert_eq!(raw_change_v2(v2h, meta.as_ptr(), meta.len(), hb, 32, pass.as_ptr(), pass.len(), pass.as_ptr(), pass.len(), std::ptr::null_mut(), ml), 4);
        assert_eq!(raw_change_v2(v2h, meta.as_ptr(), meta.len(), hb, 32, pass.as_ptr(), pass.len(), pass.as_ptr(), pass.len(), mp, std::ptr::null_mut()), 4);
        // NULL / short H -> 17 (checked after the strict meta + v2 shape guard)
        assert_eq!(raw_change_v2(0, meta.as_ptr(), meta.len(), nullp, 0, pass.as_ptr(), pass.len(), pass.as_ptr(), pass.len(), mp, ml), 17);
        assert_eq!(raw_change_v2(0, meta.as_ptr(), meta.len(), h31.as_ptr(), 31, pass.as_ptr(), pass.len(), pass.as_ptr(), pass.len(), mp, ml), 17);
        // valid args but bad handle -> 13
        assert_eq!(raw_change_v2(0, meta.as_ptr(), meta.len(), hb, 32, pass.as_ptr(), pass.len(), pass.as_ptr(), pass.len(), mp, ml), 13);
        // v1 meta -> 10 (before the handle is consulted)
        assert_eq!(raw_change_v2(0, v1_json.as_ptr(), v1_json.len(), hb, 32, pass.as_ptr(), pass.len(), pass.as_ptr(), pass.len(), mp, ml), 10);
    }
    assert!(out_ptr.is_null() && out_len == 0);

    // cbx_meta_reset_password: optional-argument convention + codes
    unsafe {
        assert_eq!(raw_reset(0, nullp, 0, pass.as_ptr(), pass.len(), nullp, 0, nullp, 0, nullp, 0, mp, ml), 4);
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), nullp, 0, nullp, 0, nullp, 0, nullp, 0, mp, ml), 4);
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), nullp, 0, nullp, 0, nullp, 0, std::ptr::null_mut(), ml), 4);
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), nullp, 0, nullp, 0, nullp, 0, mp, std::ptr::null_mut()), 4);
        // optional pair violations: NULL pointer with non-zero length -> 4
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), nullp, 32, nullp, 0, nullp, 0, mp, ml), 4);
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), nullp, 0, nullp, 5, nullp, 0, mp, ml), 4);
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), nullp, 0, nullp, 0, nullp, 1, mp, ml), 4);
        // present H with any length other than 32 -> 17
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), h31.as_ptr(), 31, nullp, 0, nullp, 0, mp, ml), 17);
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), hb, 0, nullp, 0, nullp, 0, mp, ml), 17);
        // marked v2 meta without H -> 17 whatever the other optional args
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), nullp, 0, nullp, 0, nullp, 0, mp, ml), 17);
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), nullp, 0, sb.as_ptr(), sb.len(), idb.as_ptr(), idb.len(), mp, ml), 17);
        // H present but no hardware_slot JSON -> Meta (10)
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), hb, 32, nullp, 0, idb.as_ptr(), idb.len(), mp, ml), 10);
        // valid optional args but bad handle -> 13
        assert_eq!(raw_reset(0, meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), hb, 32, sb.as_ptr(), sb.len(), idb.as_ptr(), idb.len(), mp, ml), 13);
        // pure v1 without H and bad handle -> 13 (v1 in-place fallback path)
        assert_eq!(raw_reset(0, v1_json.as_ptr(), v1_json.len(), pass.as_ptr(), pass.len(), nullp, 0, nullp, 0, nullp, 0, mp, ml), 13);
        // pure v1, no H, stray hw slot -> 4 (inconsistent optional combination)
        assert_eq!(raw_reset(0, v1_json.as_ptr(), v1_json.len(), pass.as_ptr(), pass.len(), nullp, 0, sb.as_ptr(), sb.len(), nullp, 0, mp, ml), 4);
    }
    assert!(out_ptr.is_null() && out_len == 0);

    // cbx_meta_set_duress_v2 / cbx_meta_set_delete_v2
    let durb = DURESS.as_bytes();
    let delb = DELETE.as_bytes();
    unsafe {
        assert_eq!(cbx_meta_set_duress_v2(nullp, 0, hb, 32, durb.as_ptr(), durb.len(), mp, ml), 4);
        assert_eq!(cbx_meta_set_duress_v2(meta.as_ptr(), meta.len(), hb, 32, nullp, 0, mp, ml), 4);
        assert_eq!(cbx_meta_set_duress_v2(meta.as_ptr(), meta.len(), hb, 32, durb.as_ptr(), durb.len(), std::ptr::null_mut(), ml), 4);
        assert_eq!(cbx_meta_set_duress_v2(meta.as_ptr(), meta.len(), hb, 32, durb.as_ptr(), durb.len(), mp, std::ptr::null_mut()), 4);
        assert_eq!(cbx_meta_set_duress_v2(meta.as_ptr(), meta.len(), nullp, 0, durb.as_ptr(), durb.len(), mp, ml), 17);
        assert_eq!(cbx_meta_set_duress_v2(meta.as_ptr(), meta.len(), h31.as_ptr(), 31, durb.as_ptr(), durb.len(), mp, ml), 17);
        assert_eq!(cbx_meta_set_duress_v2(v1_json.as_ptr(), v1_json.len(), hb, 32, durb.as_ptr(), durb.len(), mp, ml), 10);
        assert_eq!(cbx_meta_set_delete_v2(nullp, 0, hb, 32, delb.as_ptr(), delb.len(), mp, ml), 4);
        assert_eq!(cbx_meta_set_delete_v2(meta.as_ptr(), meta.len(), hb, 32, nullp, 0, mp, ml), 4);
        assert_eq!(cbx_meta_set_delete_v2(meta.as_ptr(), meta.len(), hb, 32, delb.as_ptr(), delb.len(), std::ptr::null_mut(), ml), 4);
        assert_eq!(cbx_meta_set_delete_v2(meta.as_ptr(), meta.len(), hb, 32, delb.as_ptr(), delb.len(), mp, std::ptr::null_mut()), 4);
        assert_eq!(cbx_meta_set_delete_v2(meta.as_ptr(), meta.len(), nullp, 0, delb.as_ptr(), delb.len(), mp, ml), 17);
        assert_eq!(cbx_meta_set_delete_v2(meta.as_ptr(), meta.len(), h31.as_ptr(), 31, delb.as_ptr(), delb.len(), mp, ml), 17);
        assert_eq!(cbx_meta_set_delete_v2(v1_json.as_ptr(), v1_json.len(), hb, 32, delb.as_ptr(), delb.len(), mp, ml), 10);
        // a v2 meta with a shape-broken hardware slot -> 10
        let mut v = val_of(&m);
        v["hardware_slot"]["ct"] = serde_json::json!("zz".repeat(48));
        let broken = str_of(&v);
        assert_eq!(cbx_meta_set_duress_v2(broken.as_ptr(), broken.len(), hb, 32, durb.as_ptr(), durb.len(), mp, ml), 10);
        assert_eq!(cbx_meta_set_delete_v2(broken.as_ptr(), broken.len(), hb, 32, delb.as_ptr(), delb.len(), mp, ml), 10);
    }
    assert!(out_ptr.is_null() && out_len == 0);

    assert_eq!(ffi_close(v1h), 0);
    assert_eq!(ffi_close(v2h), 0);
    let _ = (&mut v1m, &rk);
}

// ------------------------- 12b. FFI: maintenance ownership binding -------------------------

#[test]
fn ffi_maintenance_ownership_is_bound_to_session_vault() {
    let _g = serial();
    let start_count = cbx_session_count();

    // 两个独立的 v2 库（各自 vault_id / VMK / 密码槽 / 恢复槽）。
    let (mut ma, vma) = v2();
    let rk_a = generate_recovery_key().unwrap();
    ma.add_recovery_slot(&vma, &rk_a).unwrap();
    let meta_a = json_of(&ma);
    let (mut mb, vmb) = create_vault_v2(PW, T, ID_B, &H_A, hw_slot(2)).unwrap();
    let rk_b = generate_recovery_key().unwrap();
    mb.add_recovery_slot(&vmb, &rk_b).unwrap();
    let meta_b = json_of(&mb);

    let (rc, h_pw_a) = ffi_unlock_v2(&meta_a, PW, Some(&H_A));
    assert_eq!(rc, 0);
    let (rc, h_rec_a) = ffi_unlock_recovery(&meta_a, &rk_a);
    assert_eq!(rc, 0);
    let (rc, h_rec_b) = ffi_unlock_recovery(&meta_b, &rk_b);
    assert_eq!(rc, 0);

    let slot3_json = hw_slot_json(3);
    let rk_new = generate_recovery_key().unwrap();

    // 重置必须来自恢复密钥会话：本库的密码会话也不能重置（13），且无输出。
    let (rc, out) = ffi_reset_password(h_pw_a, &meta_a, PW_NEW, Some(&H_B), Some(&slot3_json), Some(ID_A));
    assert_eq!(rc, 13, "password-opened session must not reset the password slot");
    assert!(out.is_none());
    // 恢复会话的 vault_id 与目标不一致 → 6。
    let (rc, out) = ffi_reset_password(h_rec_a, &meta_b, PW_NEW, Some(&H_B), Some(&slot3_json), Some(ID_B));
    assert_eq!(rc, 6, "cross-vault recovery reset must be rejected");
    assert!(out.is_none());
    let (rc, out) = ffi_reset_password(h_rec_b, &meta_a, PW_NEW, Some(&H_B), Some(&slot3_json), Some(ID_A));
    assert_eq!(rc, 6);
    assert!(out.is_none());

    // add_recovery：跨库密码会话 / 恢复会话都 → 6，且无输出。
    let (rc, out) = ffi_add_recovery(h_pw_a, &meta_b, &rk_new);
    assert_eq!(rc, 6, "cross-vault add_recovery (password session) must be rejected");
    assert!(out.is_none());
    let (rc, out) = ffi_add_recovery(h_rec_a, &meta_b, &rk_new);
    assert_eq!(rc, 6, "cross-vault add_recovery (recovery session) must be rejected");
    assert!(out.is_none());
    // 无效/已关闭句柄仍是 13。
    let (rc, out) = ffi_add_recovery(0, &meta_a, &rk_new);
    assert_eq!(rc, 13);
    assert!(out.is_none());

    // 即使伪造出相同 vault_id，只要来源槽位不是目标 meta 的槽位就必须拒绝
    // （会话 VMK 不属于目标 meta）。
    let mut forged_v = val_of(&mb);
    forged_v["vault_id"] = serde_json::json!(ID_A);
    let forged = str_of(&forged_v);
    let (rc, out) = ffi_add_recovery(h_pw_a, &forged, &rk_new);
    assert_eq!(rc, 6, "same vault_id but different password slot must be rejected");
    assert!(out.is_none());
    let (rc, out) = ffi_add_recovery(h_rec_a, &forged, &rk_new);
    assert_eq!(rc, 6, "same vault_id but different recovery slot must be rejected");
    assert!(out.is_none());
    let (rc, out) = ffi_reset_password(h_rec_a, &forged, PW_NEW, Some(&H_B), Some(&slot3_json), Some(ID_A));
    assert_eq!(rc, 6, "same vault_id but different recovery slot must be rejected");
    assert!(out.is_none());

    // 本库合法路径：密码会话可加恢复槽；用新恢复密钥打开的会话可重置本库。
    let (rc, added) = ffi_add_recovery(h_pw_a, &meta_a, &rk_new);
    assert_eq!(rc, 0);
    let new_meta_a = added.unwrap();
    let (rc, h_rec_new) = ffi_unlock_recovery(&new_meta_a, &rk_new);
    assert_eq!(rc, 0);
    let (rc, reset_meta) =
        ffi_reset_password(h_rec_new, &new_meta_a, PW_NEW, Some(&H_B), Some(&slot3_json), Some(ID_A));
    assert_eq!(rc, 0, "recovery session opened from the same recovery slot may reset");
    assert!(reset_meta.is_some());

    // v1：密码会话不能重置；恢复会话只能重置自己所属的库。
    let (mut v1a, va) = create_vault(PW, T).unwrap();
    let rk_v1a = generate_recovery_key().unwrap();
    v1a.add_recovery_slot(&va, &rk_v1a).unwrap();
    let v1a_json = json_of(&v1a);
    let (mut v1b, vb) = create_vault(PW, T).unwrap();
    let rk_v1b = generate_recovery_key().unwrap();
    v1b.add_recovery_slot(&vb, &rk_v1b).unwrap();
    let v1b_json = json_of(&v1b);
    let (rc, h_v1a_pw) = ffi_unlock(&v1a_json, PW);
    assert_eq!(rc, 0);
    let (rc, h_v1a_rec) = ffi_unlock_recovery(&v1a_json, &rk_v1a);
    assert_eq!(rc, 0);
    let (rc, out) = ffi_reset_password(h_v1a_pw, &v1a_json, PW_NEW, None, None, None);
    assert_eq!(rc, 13, "v1 password-opened session must not reset");
    assert!(out.is_none());
    let (rc, out) = ffi_reset_password(h_v1a_rec, &v1b_json, PW_NEW, None, None, None);
    assert_eq!(rc, 6, "v1 cross-vault recovery reset must be rejected");
    assert!(out.is_none());
    let (rc, out) = ffi_add_recovery(h_v1a_rec, &v1b_json, &rk_new);
    assert_eq!(rc, 6, "v1 cross-vault add_recovery must be rejected");
    assert!(out.is_none());
    let (rc, out) = ffi_reset_password(h_v1a_rec, &v1a_json, PW_NEW, None, None, None);
    assert_eq!(rc, 0, "v1 recovery session resets its own vault");
    assert!(out.is_some());

    // 旧 v1 没有 vault_id 时退化为恢复槽指纹校验：同一恢复槽的会话仍可重置，
    // 另一恢复槽/另一库仍不行。
    let mut legacy = v1a.clone();
    legacy.vault_id = String::new();
    legacy.fail_count = 3;
    let legacy_json = json_of(&legacy);
    let (rc, h_legacy_rec) = ffi_unlock_recovery(&legacy_json, &rk_v1a);
    assert_eq!(rc, 0);
    let (rc, legacy_reset) =
        ffi_reset_password(h_legacy_rec, &legacy_json, "legacy-new-password", None, None, None);
    assert_eq!(rc, 0, "empty v1 vault_id must fall back to the recovery-slot fingerprint");
    assert!(legacy_reset.is_some());
    let mut legacy_b = v1b.clone();
    legacy_b.vault_id = String::new();
    let legacy_b_json = json_of(&legacy_b);
    let (rc, out) = ffi_reset_password(h_legacy_rec, &legacy_b_json, "legacy-new-password", None, None, None);
    assert_eq!(rc, 6, "empty v1 vault_id of another vault must still be rejected");
    assert!(out.is_none());
    // 同一恢复槽（即使目标带原 vault_id）仍属于同一库，允许重置。
    let (rc, out) = ffi_reset_password(h_legacy_rec, &v1a_json, "legacy-new-password", None, None, None);
    assert_eq!(rc, 0);
    assert!(out.is_some());

    for h in [h_pw_a, h_rec_a, h_rec_b, h_rec_new, h_v1a_pw, h_v1a_rec, h_legacy_rec] {
        assert_eq!(ffi_close(h), 0);
    }
    assert_eq!(cbx_session_count(), start_count);
}

// ------------------------- 13. architecture / source invariants -------------------------

#[test]
fn architecture_v2_source_invariants() {
    let _g = serial();
    let ffi_src = include_str!("../src/ffi.rs");
    // Exactly five session-opening paths (v1 create/unlock, recovery, v2 create/unlock).
    // Each binds the VMK to the source meta (origin + vault id + slot fingerprint).
    assert_eq!(ffi_src.matches("session::open_with(vmk,").count(), 5);
    for name in [
        "cbx_create_vault(",
        "cbx_unlock(",
        "cbx_unlock_with_recovery(",
        "cbx_create_vault_v2(",
        "cbx_unlock_v2(",
    ] {
        assert!(ffi_src.contains(name), "missing session-opening entry point {name}");
    }
    // New FFI exports from design §5.2 exist with the exact names.
    for name in [
        "cbx_vault_id_generate",
        "cbx_create_vault_v2",
        "cbx_unlock_v2",
        "cbx_meta_precheck_password",
        "cbx_meta_enable_hardware",
        "cbx_meta_change_password_v2",
        "cbx_meta_reset_password",
        "cbx_meta_set_duress_v2",
        "cbx_meta_set_delete_v2",
    ] {
        let sig = format!("pub unsafe extern \"C\" fn {name}(");
        assert!(ffi_src.contains(&sig), "missing FFI export {name}");
    }
    // Rust never consults meta_tag, and nothing in the crypto/FFI layer logs secrets.
    assert!(!ffi_src.contains("meta_tag"));
    let vault_src = include_str!("../src/vault.rs");
    let kdf_src = include_str!("../src/kdf.rs");
    for src in [ffi_src, vault_src, kdf_src] {
        assert!(!src.contains("println!"));
        assert!(!src.contains("eprintln!"));
        assert!(!src.contains("dbg!"));
    }
    // unlock_v2 only opens the v2 slot: no duress/delete re-check, no v1 fallback.
    let unlock_v2_body = fn_body(vault_src, "pub fn unlock_v2(");
    assert!(unlock_v2_body.contains("require_v2_hw"));
    assert!(unlock_v2_body.contains("open_slot_v2"));
    assert!(!unlock_v2_body.contains("is_duress"));
    assert!(!unlock_v2_body.contains("is_delete"));
    assert!(!unlock_v2_body.contains("self.unlock("));
    // precheck checks delete before duress and never touches the slots.
    let precheck_body = fn_body(vault_src, "pub fn precheck(");
    let del_at = precheck_body.find("is_delete").expect("precheck delete check");
    let dur_at = precheck_body.find("is_duress").expect("precheck duress check");
    assert!(del_at < dur_at, "delete must be checked before duress");
    assert!(!precheck_body.contains("password_slot"));
    assert!(!precheck_body.contains("hardware_slot"));
    assert!(!precheck_body.contains("argon_salt"));
    // v2 hash is a separate domain from v1.
    assert!(kdf_src.contains("cbx/vault/v2"));
    assert!(kdf_src.contains("cbx/slot-key/v2"));
    assert!(kdf_src.contains("cbx/slot-key/v1"));
}
