//! CBBX 备份「硬件解绑」meta 变体（备份解密只需主密码）：
//! `export_unbound` / `cbx_meta_export_unbound` 把 v2（或 v1）meta 的密钥槽换成
//! 无 H 的 v1 兼容槽，产出纯 v1 形态 meta（vault 数据/对象/索引不变）。
//!
//! 用户拍板的安全取舍：备份只由主密码保护、可被离线爆破，换取换机 / 清数据后
//! 主密码可救回数据；恢复到设备后由既有 v1→v2 迁移自动重建硬件绑定。
//!
//! 测试沿用 fast TEST KDF tier；`H` 用字面 32 字节值，`hardware_slot.ct` 是
//! 语法有效的占位密文（Rust 从不解它）。

use cbx_core::ffi::*;
use cbx_core::kdf::KdfParams;
use cbx_core::mem::Vmk;
use cbx_core::vault::{
    create_vault, create_vault_v2, generate_recovery_key, unbound_vault_id, HardwareSlot,
    LockShortcut, VaultMeta, META_SCHEMA_V1, META_SCHEMA_V2,
};

const T: KdfParams = KdfParams::TEST;
const PW: &str = "correct horse battery staple";
const PW_NEW: &str = "a brand new master password 42";
const DURESS: &str = "duress-password-8";
const DELETE: &str = "delete-password-8";
const H_A: [u8; 32] = [0x22; 32];
const H_B: [u8; 32] = [0x33; 32];
const ID_A: &str = "v2-0123456789abcdef";

// ------------------------- helpers -------------------------

/// 本文件内的 FFI 会话表是进程全局的；文件内测试串行化。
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

fn hw_slot(seed: u8) -> HardwareSlot {
    HardwareSlot {
        v: 1,
        nonce: hex::encode([seed; 12]),
        ct: hex::encode([seed.wrapping_mul(3).wrapping_add(1); 48]),
    }
}

/// v2 库 + 恢复槽 + 胁迫/删除 verifier + 非零 fail_count + meta_tag。
fn v2_rich() -> (VaultMeta, Vmk, String) {
    let (mut m, k) = create_vault_v2(PW, T, ID_A, &H_A, hw_slot(1)).unwrap();
    let rk = generate_recovery_key().unwrap();
    m.add_recovery_slot(&k, &rk).unwrap();
    m.set_duress_v2(DURESS, &H_A).unwrap();
    m.set_delete_v2(DELETE, &H_A).unwrap();
    m.fail_count = 5;
    m.meta_tag = Some("ks-hmac-sha256:v1:opaque-native-value".into());
    (m, k, rk)
}

/// v1 库（含恢复槽 + 胁迫/删除 + fail_count + tag）。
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

fn take_buf(ptr: *mut u8, len: usize) -> Vec<u8> {
    let v = unsafe { std::slice::from_raw_parts(ptr, len).to_vec() };
    unsafe { cbx_free(ptr, len) };
    v
}

fn ffi_create_v2(pass: &str, vault_id: &str, hw: &[u8], slot_json: &str) -> (i32, Option<String>, u64) {
    let mut out_ptr: *mut u8 = std::ptr::null_mut();
    let mut out_len: usize = 0;
    let mut handle: u64 = 0;
    let rc = unsafe {
        cbx_create_vault_v2(
            pass.as_ptr(),
            pass.len(),
            T.m_kib,
            T.t,
            T.p,
            vault_id.as_ptr(),
            vault_id.len(),
            hw.as_ptr(),
            hw.len(),
            slot_json.as_ptr(),
            slot_json.len(),
            &mut out_ptr,
            &mut out_len,
            &mut handle,
        )
    };
    if rc == 0 {
        (rc, Some(String::from_utf8(take_buf(out_ptr, out_len)).unwrap()), handle)
    } else {
        (rc, None, handle)
    }
}

fn ffi_export_unbound(
    handle: u64,
    meta: &str,
    pass: &str,
    hw: Option<&[u8]>,
) -> (i32, Option<String>) {
    let mut out_ptr: *mut u8 = std::ptr::null_mut();
    let mut out_len: usize = 0;
    let (hw_ptr, hw_len) = match hw {
        Some(h) => (h.as_ptr(), h.len()),
        None => (std::ptr::null(), 0usize),
    };
    let rc = unsafe {
        cbx_meta_export_unbound(
            handle,
            meta.as_ptr(),
            meta.len(),
            pass.as_ptr(),
            pass.len(),
            hw_ptr,
            hw_len,
            &mut out_ptr,
            &mut out_len,
        )
    };
    if rc == 0 {
        (rc, Some(String::from_utf8(take_buf(out_ptr, out_len)).unwrap()))
    } else {
        (rc, None)
    }
}

fn ffi_unlock(meta: &str, pass: &str) -> (i32, u64) {
    let mut handle: u64 = 0;
    let rc = unsafe { cbx_unlock(meta.as_ptr(), meta.len(), pass.as_ptr(), pass.len(), &mut handle) };
    (rc, handle)
}

fn ffi_unlock_v2(meta: &str, pass: &str, hw: Option<&[u8]>) -> (i32, u64) {
    let mut handle: u64 = 0;
    let (hw_ptr, hw_len) = match hw {
        Some(h) => (h.as_ptr(), h.len()),
        None => (std::ptr::null(), 0usize),
    };
    let rc = unsafe {
        cbx_unlock_v2(
            meta.as_ptr(),
            meta.len(),
            pass.as_ptr(),
            pass.len(),
            hw_ptr,
            hw_len,
            &mut handle,
        )
    };
    (rc, handle)
}

fn ffi_close(handle: u64) -> i32 {
    unsafe { cbx_close(handle) }
}

// ------------------------- 1. 核心变换 -------------------------

#[test]
fn export_unbound_v2_meta_is_plain_v1_and_keeps_source_untouched() {
    let _g = serial();
    let (m, vmk, rk) = v2_rich();
    let before = m.to_json().unwrap();

    let unbound = m.export_unbound(&vmk, PW, Some(&H_A)).unwrap();

    // 纯 v1 形态：无 hardware_slot、schema=1、非 v2- id、无签名字段。
    assert!(unbound.hardware_slot.is_none());
    assert_eq!(unbound.schema, META_SCHEMA_V1);
    assert!(!unbound.vault_id.starts_with("v2-"));
    assert_eq!(unbound.vault_id, "v-0123456789abcdef"); // hex 核心保留，可追溯
    assert!(unbound.meta_tag.is_none());
    // 严格解析通过（旧解锁代码路径的准入条件）。
    let reparsed = VaultMeta::from_json(&unbound.to_json().unwrap()).unwrap();
    assert_eq!(reparsed, unbound);

    // 其余字段保留。
    assert_eq!(unbound.kdf, m.kdf);
    assert_eq!(unbound.recovery_slot, m.recovery_slot);
    assert_eq!(unbound.recovery_salt, m.recovery_salt);
    assert_eq!(unbound.duress, m.duress);
    assert_eq!(unbound.delete, m.delete);
    assert_eq!(unbound.fail_count, 5);
    // 换新盐 + 新密码槽（v1 语义），不复用 v2 槽。
    assert_ne!(unbound.argon_salt, m.argon_salt);
    assert_ne!(unbound.password_slot, m.password_slot);

    // 原 meta 完全不受影响。
    assert_eq!(m.to_json().unwrap(), before);
    assert!(m.hardware_slot.is_some());
    assert_eq!(m.schema, META_SCHEMA_V2);
    assert!(m.meta_tag.is_some());

    // v1 解锁路径直接可解（无需 H），恢复槽/快捷判定不受影响。
    let vmk2 = unbound.unlock(PW).unwrap();
    assert_eq!(vmk2.as_bytes(), vmk.as_bytes());
    expect_code(unbound.unlock("wrong password"), 8);
    assert_eq!(unbound.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());
    assert_eq!(unbound.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    assert_eq!(unbound.precheck(DURESS).unwrap(), Some(LockShortcut::Duress));
    // duress / delete 密码在解锁时仍然短路（9 / 16），绝不开真槽。
    expect_code(unbound.unlock(DURESS), 9);
    expect_code(unbound.unlock(DELETE), 16);
}

#[test]
fn export_unbound_verifies_password_hardware_secret_and_session_vmk() {
    let _g = serial();
    let (m, vmk, _rk) = v2_rich();

    // 错密码 / 错 H → BadPassword (8)。
    expect_code(m.export_unbound(&vmk, "wrong password", Some(&H_A)), 8);
    expect_code(m.export_unbound(&vmk, PW, Some(&H_B)), 8);
    // v2 meta 缺 H → HardwareRequired (17)。
    expect_code(m.export_unbound(&vmk, PW, None), 17);
    // 跨库 VMK → Corrupted (6)。
    let (_m2, other_vmk) = create_vault_v2(PW, T, "v2-abcdef0123456789", &H_A, hw_slot(2)).unwrap();
    expect_code(m.export_unbound(&other_vmk, PW, Some(&H_A)), 6);
    // 空密码 → Meta (10)。
    expect_code(m.export_unbound(&vmk, "", Some(&H_A)), 10);

    // v1 meta：v1 槽直接验证，无需 H。
    let (v1, v1_vmk, _rk) = v1_rich();
    let unbound = v1.export_unbound(&v1_vmk, PW, None).unwrap();
    assert_eq!(unbound.unlock(PW).unwrap().as_bytes(), v1_vmk.as_bytes());
    expect_code(v1.export_unbound(&v1_vmk, "wrong password", None), 8);
    // v1 meta 传 H 也无妨（不看 H）。
    let unbound2 = v1.export_unbound(&v1_vmk, PW, Some(&H_A)).unwrap();
    assert_eq!(unbound2.unlock(PW).unwrap().as_bytes(), v1_vmk.as_bytes());
}

#[test]
fn export_unbound_is_idempotent_and_v1_maintenance_works() {
    let _g = serial();
    let (m, vmk, _rk) = v2_rich();
    let u1 = m.export_unbound(&vmk, PW, Some(&H_A)).unwrap();
    // 对解绑 meta 再导出（v1 槽验证路径）仍得到合法 v1 形态。
    let u2 = u1.export_unbound(&vmk, PW, None).unwrap();
    assert_eq!(u2.schema, META_SCHEMA_V1);
    assert!(u2.hardware_slot.is_none());
    assert_eq!(u2.unlock(PW).unwrap().as_bytes(), vmk.as_bytes());

    // 解绑 meta 上的 v1 维护操作（改密 / 胁迫 / 删除）全部可用。
    let mut u3 = u1.clone();
    u3.change_password(PW, PW_NEW).unwrap();
    assert_eq!(u3.unlock(PW_NEW).unwrap().as_bytes(), vmk.as_bytes());
    expect_code(u3.unlock(PW), 8);
    let mut u4 = u1.clone();
    u4.set_duress("another duress-9").unwrap();
    u4.set_delete("another delete-9").unwrap();
    assert_eq!(u4.is_duress("another duress-9").unwrap(), true);
    assert_eq!(u4.is_delete("another delete-9").unwrap(), true);
    // 新密码撞 duress/delete 仍被 Policy (15) 拒绝。
    let mut u5 = u1.clone();
    expect_code(u5.change_password(PW, DURESS), 15);
    expect_code(u5.change_password(PW, DELETE), 15);
}

#[test]
fn unbound_meta_relocks_hardware_via_v1_to_v2_migration() {
    let _g = serial();
    // 恢复到设备后的重建绑定闭环：解绑 meta 解锁成功 → 既有 enable_hardware
    // 迁移重建硬件绑定（新 H / 新硬件槽 / 新 v2- id）。
    let (m, vmk, rk) = v2_rich();
    let unbound = m.export_unbound(&vmk, PW, Some(&H_A)).unwrap();

    let mut restored = unbound.clone();
    let new_id = "v2-fedcba9876543210";
    restored.enable_hardware(&H_B, hw_slot(9), new_id, PW).unwrap();
    // 重建绑定后：schema=2 / 新 v2- id / hardware_slot；同一 VMK。
    assert_eq!(restored.schema, META_SCHEMA_V2);
    assert_eq!(restored.vault_id, new_id);
    assert!(restored.hardware_slot.is_some());
    assert_eq!(restored.unlock_v2(PW, &H_B).unwrap().as_bytes(), vmk.as_bytes());
    // 旧 v1 KEK 不再可用（防降级语义恢复）。
    expect_code(restored.unlock(PW), 17);
    // 恢复槽与 duress/delete 保留。
    assert_eq!(restored.unlock_with_recovery(&rk).unwrap().as_bytes(), vmk.as_bytes());
    assert_eq!(restored.precheck(DELETE).unwrap(), Some(LockShortcut::Delete));
    // 恢复会话（恢复密钥）重建绑定同样可行：reset_password 带 hw。
    let mut via_reset = unbound.clone();
    via_reset
        .reset_password(Some((&H_A, hw_slot(3))), PW_NEW, Some(new_id), &vmk)
        .unwrap();
    assert_eq!(via_reset.schema, META_SCHEMA_V2);
    assert_eq!(via_reset.unlock_v2(PW_NEW, &H_A).unwrap().as_bytes(), vmk.as_bytes());
    assert_eq!(via_reset.fail_count, 0);
}

#[test]
fn unbound_vault_id_maps_v2_prefix_and_passes_through() {
    assert_eq!(unbound_vault_id("v2-0123456789abcdef"), "v-0123456789abcdef");
    assert_eq!(unbound_vault_id("v-0123456789abcdef"), "v-0123456789abcdef");
    assert_eq!(unbound_vault_id("v2-"), "v-");
    assert_eq!(unbound_vault_id(""), "");
    // v1 形态 id 保持 v1 合法性（不带 v2- 防降级标记）。
    for id in ["v-0123456789abcdef", "legacy-id", ""] {
        assert!(!unbound_vault_id(id).starts_with("v2-"));
    }
}

// ------------------------- 2. FFI 契约 -------------------------

#[test]
fn ffi_export_unbound_roundtrip_and_legacy_unlock_compatibility() {
    let _g = serial();
    let slot_json = serde_json::to_string(&hw_slot(1)).unwrap();
    let (rc, meta_opt, handle) = ffi_create_v2(PW, ID_A, &H_A, &slot_json);
    assert_eq!(rc, 0);
    let meta = meta_opt.unwrap();

    // 导出解绑 meta。
    let (rc, unbound_opt) = ffi_export_unbound(handle, &meta, PW, Some(&H_A));
    assert_eq!(rc, 0);
    let unbound = unbound_opt.unwrap();
    let parsed = VaultMeta::from_json(&unbound).unwrap();
    assert!(parsed.hardware_slot.is_none());
    assert_eq!(parsed.schema, META_SCHEMA_V1);
    assert!(!parsed.vault_id.starts_with("v2-"));

    // 旧解锁代码路径（cbx_unlock，strict 解析 + v1 槽）直接可开。
    let (rc, h2) = ffi_unlock(&unbound, PW);
    assert_eq!(rc, 0);
    assert!(h2 != 0);
    // 两个会话 VMK 一致：同一对象在两个会话下都能解（备份数据不变）。
    let name = b"photo.jpg";
    let mut enc_ptr: *mut u8 = std::ptr::null_mut();
    let mut enc_len: usize = 0;
    let plain = b"backup payload";
    let rc = unsafe {
        cbx_encrypt_bytes(
            handle,
            name.as_ptr(),
            name.len(),
            plain.as_ptr(),
            plain.len(),
            &mut enc_ptr,
            &mut enc_len,
        )
    };
    assert_eq!(rc, 0);
    let enc = take_buf(enc_ptr, enc_len);
    let mut dec_ptr: *mut u8 = std::ptr::null_mut();
    let mut dec_len: usize = 0;
    let rc = unsafe {
        cbx_decrypt_bytes(h2, enc.as_ptr(), enc.len(), &mut dec_ptr, &mut dec_len)
    };
    assert_eq!(rc, 0);
    assert_eq!(take_buf(dec_ptr, dec_len), plain.to_vec());
    assert_eq!(ffi_close(h2), 0);

    // 错密码 → 8；v2 meta 缺 H → 17；跨库句柄 → 6；NULL 参数 → 4。
    assert_eq!(ffi_export_unbound(handle, &meta, "wrong password", Some(&H_A)).0, 8);
    assert_eq!(ffi_export_unbound(handle, &meta, PW, None).0, 17);
    assert_eq!(
        unsafe {
            cbx_meta_export_unbound(
                handle,
                std::ptr::null(),
                0,
                PW.as_ptr(),
                PW.len(),
                H_A.as_ptr(),
                H_A.len(),
                std::ptr::null_mut(),
                std::ptr::null_mut(),
            )
        },
        4
    );
    assert_eq!(
        unsafe {
            cbx_meta_export_unbound(
                handle,
                meta.as_ptr(),
                meta.len(),
                PW.as_ptr(),
                PW.len(),
                H_A.as_ptr(),
                H_A.len(),
                std::ptr::null_mut(),
                std::ptr::null_mut(),
            )
        },
        4
    );
    // 跨库句柄：另一个库的会话 + 本库 meta → Corrupted (6)。
    let slot_json2 = serde_json::to_string(&hw_slot(2)).unwrap();
    let (rc, _m2, handle_other) = ffi_create_v2(PW, "v2-abcdef0123456789", &H_A, &slot_json2);
    assert_eq!(rc, 0);
    assert_eq!(ffi_export_unbound(handle_other, &meta, PW, Some(&H_A)).0, 6);
    assert_eq!(ffi_close(handle_other), 0);

    assert_eq!(ffi_close(handle), 0);
}

#[test]
fn ffi_export_unbound_from_v1_meta_and_null_argument_matrix() {
    let _g = serial();
    let (mut m, vmk, _rk) = v1_rich();
    let meta = m.to_json().unwrap();
    let handle = {
        let mut h: u64 = 0;
        let rc = unsafe { cbx_unlock(meta.as_ptr(), meta.len(), PW.as_ptr(), PW.len(), &mut h) };
        assert_eq!(rc, 0);
        h
    };
    // v1 meta：不需要 H。
    let (rc, unbound_opt) = ffi_export_unbound(handle, &meta, PW, None);
    assert_eq!(rc, 0);
    let unbound = unbound_opt.unwrap();
    let parsed = VaultMeta::from_json(&unbound).unwrap();
    assert!(parsed.hardware_slot.is_none());
    assert_eq!(parsed.unlock(PW).unwrap().as_bytes(), vmk.as_bytes());
    // v1 源 meta 不受影响。
    assert_eq!(m.to_json().unwrap(), meta);
    m.fail_count = 7;

    // NULL 参数矩阵。
    let mut out_ptr: *mut u8 = std::ptr::null_mut();
    let mut out_len: usize = 0;
    assert_eq!(
        unsafe {
            cbx_meta_export_unbound(
                handle,
                std::ptr::null(),
                0,
                PW.as_ptr(),
                PW.len(),
                std::ptr::null(),
                0,
                &mut out_ptr,
                &mut out_len,
            )
        },
        4
    );
    assert_eq!(
        unsafe {
            cbx_meta_export_unbound(
                handle,
                meta.as_ptr(),
                meta.len(),
                std::ptr::null(),
                0,
                std::ptr::null(),
                0,
                &mut out_ptr,
                &mut out_len,
            )
        },
        4
    );
    assert_eq!(
        unsafe {
            cbx_meta_export_unbound(
                handle,
                meta.as_ptr(),
                meta.len(),
                PW.as_ptr(),
                PW.len(),
                std::ptr::null(),
                0,
                std::ptr::null_mut(),
                &mut out_len,
            )
        },
        4
    );
    // 无效会话 → BadSession (13)。
    assert_eq!(ffi_export_unbound(999_999, &meta, PW, None).0, 13);
    assert_eq!(ffi_close(handle), 0);
}
