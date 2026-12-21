//! M0 vector test suite for cbx_core: CBOX / vault.meta / index / CBBX / KDF / session / FFI.

use cbx_core::backup::{BackupReader, BackupWriter};
use cbx_core::format::{
    decrypt_object_bytes, encrypt_object_bytes, encrypt_object_with, inspect_header, Header, Manifest,
    DEFAULT_SEG_SIZE, HEADER_LEN, WRAPPED_DEK_LEN,
};
use cbx_core::index::{decrypt_index, encrypt_index};
use cbx_core::kdf::{derive_slot_key, hkdf32, KdfParams};
use cbx_core::mem::Vmk;
use cbx_core::util::ct_eq;
use cbx_core::vault::{
    create_vault, decode_recovery_key, generate_recovery_key, VaultMeta,
};
use cbx_core::{session, CbxError};
use sha2::{Digest, Sha256};
use std::io::Cursor;

const T: KdfParams = KdfParams::TEST;

fn vmk(seed: u8) -> Vmk {
    Vmk::new([seed; 32])
}

fn enc(vmk: &Vmk, plain: &[u8]) -> (Vec<u8>, Manifest) {
    encrypt_object_bytes(vmk, plain, Manifest::new("a.bin", "application/octet-stream")).unwrap()
}

fn small_enc(vmk: &Vmk, plain: &[u8], seg: u32) -> (Vec<u8>, Manifest) {
    let mut out = Vec::new();
    let m = encrypt_object_with(
        vmk,
        &mut &plain[..],
        &mut out,
        Manifest::new("a.bin", "application/octet-stream"),
        seg,
        1_700_000_000,
    )
    .unwrap();
    (out, m)
}

fn meta_test() -> (VaultMeta, Vmk) {
    create_vault("correct horse battery", T).unwrap()
}

// ------------------------- CBOX -------------------------

#[test]
fn cbox_roundtrip_empty() {
    let k = vmk(1);
    let (ct, m) = enc(&k, b"");
    assert_eq!(m.size, 0);
    assert_eq!(m.seg_count, 0);
    let (m2, pt) = decrypt_object_bytes(&k, &ct).unwrap();
    assert_eq!(m2, m);
    assert!(pt.is_empty());
}

#[test]
fn cbox_roundtrip_small() {
    let k = vmk(2);
    let (ct, m) = enc(&k, b"hello cipher shield");
    let (m2, pt) = decrypt_object_bytes(&k, &ct).unwrap();
    assert_eq!(&pt, b"hello cipher shield");
    assert_eq!(m2.plain_sha256, m.plain_sha256);
}

#[test]
fn cbox_roundtrip_exact_one_segment() {
    let k = vmk(3);
    let plain = vec![0xABu8; DEFAULT_SEG_SIZE as usize];
    let (ct, m) = enc(&k, &plain);
    assert_eq!(m.seg_count, 1);
    let (_, pt) = decrypt_object_bytes(&k, &ct).unwrap();
    assert!(pt == plain);
}

#[test]
fn cbox_roundtrip_multi_segment() {
    let k = vmk(4);
    let plain: Vec<u8> = (0..(DEFAULT_SEG_SIZE as usize * 5 / 2 + 123)).map(|i| (i % 251) as u8).collect();
    let (ct, m) = enc(&k, &plain);
    assert_eq!(m.seg_count, 3);
    let (_, pt) = decrypt_object_bytes(&k, &ct).unwrap();
    assert!(pt == plain);
}

#[test]
fn cbox_header_layout() {
    let k = vmk(5);
    let (ct, _) = enc(&k, b"x");
    assert_eq!(&ct[0..4], b"CBOX");
    assert_eq!(u16::from_be_bytes([ct[4], ct[5]]), 1);
    assert_eq!(u16::from_be_bytes([ct[6], ct[7]]), 1);
    assert_eq!(u32::from_be_bytes([ct[52], ct[53], ct[54], ct[55]]), DEFAULT_SEG_SIZE);
    assert_eq!(u16::from_be_bytes([ct[56], ct[57]]), 48);
    assert!(ct[58..64].iter().all(|&b| b == 0));
    assert_eq!(HEADER_LEN, 64);
    assert_eq!(WRAPPED_DEK_LEN, 48);
    let h = inspect_header(&ct).unwrap();
    assert_eq!(h.seg_size, DEFAULT_SEG_SIZE);
    assert_eq!(h.wrapped_dek_len, 48);
    assert_eq!(h.obj_salt.len(), 16);
    assert_eq!(h.wrap_nonce.len(), 12);
    assert_eq!(h.trailer_nonce.len(), 8);
}

#[test]
fn cbox_wrong_vmk_fails() {
    let (ct, _) = enc(&vmk(6), b"secret");
    let e = decrypt_object_bytes(&vmk(7), &ct).err().unwrap();
    assert_eq!(e.code(), CbxError::Corrupted.code());
}

#[test]
fn cbox_tamper_wrapped_dek_fails() {
    let k = vmk(8);
    let (mut ct, _) = enc(&k, b"secret");
    ct[70] ^= 1;
    assert_eq!(decrypt_object_bytes(&k, &ct).err().unwrap().code(), CbxError::Corrupted.code());
}

#[test]
fn cbox_tamper_header_salt_fails() {
    let k = vmk(9);
    let (mut ct, _) = enc(&k, b"secret");
    ct[16] ^= 1;
    let e = decrypt_object_bytes(&k, &ct).err().unwrap();
    assert!(e.code() == CbxError::Corrupted.code() || e.code() == CbxError::Malformed.code());
}

#[test]
fn cbox_tamper_body_first_byte_fails() {
    let k = vmk(10);
    let (mut ct, _) = enc(&k, b"secret payload");
    ct[HEADER_LEN + WRAPPED_DEK_LEN] ^= 0x80;
    assert_eq!(decrypt_object_bytes(&k, &ct).err().unwrap().code(), CbxError::Corrupted.code());
}

#[test]
fn cbox_tamper_body_last_byte_fails() {
    let k = vmk(11);
    let (ct, _) = small_enc(&k, &vec![7u8; 2000], 1024);
    let mut ct2 = ct.clone();
    // body ends at len - 8 - trailer_ct_len; trailer_ct_len is in suffix before magic
    let tlen = u32::from_be_bytes(ct2[ct2.len() - 8..ct2.len() - 4].try_into().unwrap()) as usize;
    let body_end = ct2.len() - 8 - tlen;
    ct2[body_end - 1] ^= 1;
    assert_eq!(decrypt_object_bytes(&k, &ct2).err().unwrap().code(), CbxError::Corrupted.code());
}

#[test]
fn cbox_truncate_last_byte_fails() {
    let k = vmk(12);
    let (ct, _) = enc(&k, b"abcdef");
    let e = decrypt_object_bytes(&k, &ct[..ct.len() - 1]).err().unwrap();
    assert_eq!(e.code(), CbxError::Truncated.code());
}

#[test]
fn cbox_truncate_trailer_magic_fails() {
    let k = vmk(13);
    let (ct, _) = enc(&k, b"abcdef");
    let e = decrypt_object_bytes(&k, &ct[..ct.len() - 4]).err().unwrap();
    assert_eq!(e.code(), CbxError::Truncated.code());
}

#[test]
fn cbox_truncate_half_body_is_detected() {
    let k = vmk(14);
    let (ct, _) = small_enc(&k, &vec![9u8; 4096], 1024);
    // Keep header+wrapped and the trailer, drop one body segment worth of bytes.
    let tlen = u32::from_be_bytes(ct[ct.len() - 8..ct.len() - 4].try_into().unwrap()) as usize;
    let trailer = &ct[ct.len() - 8 - tlen..];
    let mut broken = ct[..HEADER_LEN + WRAPPED_DEK_LEN].to_vec();
    let body_len = ct.len() - 8 - tlen - HEADER_LEN - WRAPPED_DEK_LEN;
    broken.extend_from_slice(&ct[HEADER_LEN + WRAPPED_DEK_LEN..HEADER_LEN + WRAPPED_DEK_LEN + body_len / 2]);
    broken.extend_from_slice(trailer);
    let e = decrypt_object_bytes(&k, &broken).err().unwrap();
    assert!(e.code() == CbxError::Truncated.code() || e.code() == CbxError::Corrupted.code());
}

#[test]
fn cbox_manifest_swap_between_objects_fails() {
    let k = vmk(15);
    let (a, _) = small_enc(&k, b"first object data", 1024);
    let (b, _) = small_enc(&k, b"second object data", 1024);
    let split = |ct: &[u8]| -> (Vec<u8>, Vec<u8>) {
        let tlen = u32::from_be_bytes(ct[ct.len() - 8..ct.len() - 4].try_into().unwrap()) as usize;
        (ct[..ct.len() - 8 - tlen].to_vec(), ct[ct.len() - 8 - tlen..].to_vec())
    };
    let (ha, _ta) = split(&a);
    let (_hb, tb) = split(&b);
    let mut mixed = ha.clone();
    mixed.extend_from_slice(&tb);
    let e = decrypt_object_bytes(&k, &mixed).err().unwrap();
    assert_eq!(e.code(), CbxError::Corrupted.code());
}

#[test]
fn cbox_swapped_segments_fail() {
    let k = vmk(16);
    let plain: Vec<u8> = (0..3072).map(|i| (i % 256) as u8).collect();
    let (ct, _) = small_enc(&k, &plain, 1024);
    let body = HEADER_LEN + WRAPPED_DEK_LEN;
    let seg_ct = 1024 + 16;
    let mut c2 = ct.clone();
    let s0 = ct[body..body + seg_ct].to_vec();
    let s1 = ct[body + seg_ct..body + 2 * seg_ct].to_vec();
    c2[body..body + seg_ct].copy_from_slice(&s1);
    c2[body + seg_ct..body + 2 * seg_ct].copy_from_slice(&s0);
    assert_eq!(decrypt_object_bytes(&k, &c2).err().unwrap().code(), CbxError::Corrupted.code());
}

#[test]
fn cbox_duplicated_segment_fails() {
    let k = vmk(17);
    let plain: Vec<u8> = (0..3072).map(|i| (i % 256) as u8).collect();
    let (ct, _) = small_enc(&k, &plain, 1024);
    let body = HEADER_LEN + WRAPPED_DEK_LEN;
    let seg_ct = 1024 + 16;
    let mut c2 = ct.clone();
    let s0 = ct[body..body + seg_ct].to_vec();
    c2[body + seg_ct..body + 2 * seg_ct].copy_from_slice(&s0);
    assert_eq!(decrypt_object_bytes(&k, &c2).err().unwrap().code(), CbxError::Corrupted.code());
}

#[test]
fn cbox_header_bad_magic() {
    let (mut ct, _) = enc(&vmk(18), b"x");
    ct[0] = b'X';
    assert_eq!(decrypt_object_bytes(&vmk(18), &ct).err().unwrap().code(), CbxError::Malformed.code());
}

#[test]
fn cbox_header_bad_version() {
    let (mut ct, _) = enc(&vmk(19), b"x");
    ct[5] = 2;
    assert_eq!(decrypt_object_bytes(&vmk(19), &ct).err().unwrap().code(), CbxError::Malformed.code());
}

#[test]
fn cbox_header_bad_flags() {
    let (mut ct, _) = enc(&vmk(20), b"x");
    ct[7] = 0;
    assert_eq!(decrypt_object_bytes(&vmk(20), &ct).err().unwrap().code(), CbxError::Malformed.code());
}

#[test]
fn cbox_header_reserved_nonzero() {
    let (mut ct, _) = enc(&vmk(21), b"x");
    ct[63] = 1;
    assert_eq!(decrypt_object_bytes(&vmk(21), &ct).err().unwrap().code(), CbxError::Malformed.code());
}

#[test]
fn cbox_header_bad_seg_size() {
    let k = vmk(22);
    let (mut ct, _) = enc(&k, b"x");
    ct[52..56].copy_from_slice(&0u32.to_be_bytes());
    assert_eq!(decrypt_object_bytes(&k, &ct).err().unwrap().code(), CbxError::Malformed.code());
    let (mut ct2, _) = enc(&k, b"x");
    ct2[52..56].copy_from_slice(&(64u32 * 1024 * 1024).to_be_bytes());
    assert_eq!(decrypt_object_bytes(&k, &ct2).err().unwrap().code(), CbxError::Malformed.code());
}

#[test]
fn cbox_header_bad_wrapped_dek_len() {
    let k = vmk(23);
    let (mut ct, _) = enc(&k, b"x");
    ct[56..58].copy_from_slice(&47u16.to_be_bytes());
    assert_eq!(decrypt_object_bytes(&k, &ct).err().unwrap().code(), CbxError::Malformed.code());
}

#[test]
fn cbox_trailer_len_field_abuse() {
    let k = vmk(24);
    let (ct, _) = enc(&k, b"xyz");
    let mut a = ct.clone();
    let n = a.len();
    a[n - 8..n - 4].copy_from_slice(&0u32.to_be_bytes());
    assert_eq!(decrypt_object_bytes(&k, &a).err().unwrap().code(), CbxError::Malformed.code());
    let mut b = ct.clone();
    b[n - 8..n - 4].copy_from_slice(&(999_999u32).to_be_bytes());
    assert_eq!(decrypt_object_bytes(&k, &b).err().unwrap().code(), CbxError::Malformed.code());
}

#[test]
fn cbox_appended_garbage_fails() {
    let k = vmk(25);
    let (mut ct, _) = enc(&k, b"xyz");
    ct.extend_from_slice(b"garbage!");
    let e = decrypt_object_bytes(&k, &ct).err().unwrap();
    assert!(e.code() == CbxError::Truncated.code() || e.code() == CbxError::Malformed.code());
}

#[test]
fn cbox_prepended_garbage_fails() {
    let k = vmk(26);
    let (ct, _) = enc(&k, b"xyz");
    let mut c2 = b"JUNK".to_vec();
    c2.extend_from_slice(&ct);
    assert_eq!(decrypt_object_bytes(&k, &c2).err().unwrap().code(), CbxError::Malformed.code());
}

#[test]
fn cbox_manifest_metadata_preserved() {
    let k = vmk(27);
    let m = Manifest::new("照片/假期 2026.jpg", "image/jpeg").with_dims(4032, 3024, 0);
    let (ct, m1) = encrypt_object_bytes(&k, b"fakejpegdata", m).unwrap();
    let (m2, _) = decrypt_object_bytes(&k, &ct).unwrap();
    assert_eq!(m2.file_name, "照片/假期 2026.jpg");
    assert_eq!(m2.mime, "image/jpeg");
    assert_eq!((m2.width, m2.height, m2.duration_ms), (4032, 3024, 0));
    assert_eq!(m1, m2);
}

#[test]
fn cbox_sha256_matches_plaintext() {
    let k = vmk(28);
    let plain = b"the quick brown fox jumps over the lazy dog";
    let (_, m) = enc(&k, plain);
    let expect = hex::encode(Sha256::digest(plain));
    assert_eq!(m.plain_sha256, expect);
}

#[test]
fn cbox_encryptions_are_randomized() {
    let k = vmk(29);
    let (a, _) = enc(&k, b"same plaintext");
    let (b, _) = enc(&k, b"same plaintext");
    assert_ne!(a[16..32], b[16..32]); // objSalt
    assert_ne!(a[32..44], b[32..44]); // wrapNonce
    assert_ne!(a, b);
}

#[test]
fn cbox_custom_small_segment_size_roundtrip() {
    let k = vmk(30);
    let plain: Vec<u8> = (0..10_000).map(|i| (i * 7 % 253) as u8).collect();
    let (ct, m) = small_enc(&k, &plain, 1024);
    assert_eq!(m.seg_count, 10);
    let (_, pt) = decrypt_object_bytes(&k, &ct).unwrap();
    assert!(pt == plain);
}

#[test]
fn cbox_multi_segment_5mib_roundtrip() {
    let k = vmk(31);
    let plain: Vec<u8> = (0..(5 * 1024 * 1024 + 17)).map(|i| (i % 199) as u8).collect();
    let (ct, m) = enc(&k, &plain);
    assert_eq!(m.seg_count, 6);
    let (_, pt) = decrypt_object_bytes(&k, &ct).unwrap();
    assert_eq!(pt.len(), plain.len());
    assert!(pt == plain);
}

#[test]
fn cbox_ciphertext_hides_plaintext_marker() {
    let k = vmk(32);
    let marker = b"UNIQUE_PLAINTEXT_MARKER_1234567890";
    let (ct, _) = enc(&k, marker);
    let needle = b"UNIQUE_PLAINTEXT";
    let found = ct.windows(needle.len()).any(|w| w == needle);
    assert!(!found);
}

#[test]
fn cbox_body_length_accounting() {
    let k = vmk(33);
    let plain = vec![0x5Au8; 1500];
    let (ct, m) = small_enc(&k, &plain, 1024);
    let tlen = u32::from_be_bytes(ct[ct.len() - 8..ct.len() - 4].try_into().unwrap()) as usize;
    let total = HEADER_LEN + WRAPPED_DEK_LEN + plain.len() + (m.seg_count as usize) * 16 + tlen + 8;
    assert_eq!(total, ct.len());
}

#[test]
fn cbox_short_input_is_truncated() {
    let k = vmk(34);
    for len in [0usize, 10, 63, 64, 100, 111, 112] {
        let data = vec![0u8; len];
        let e = decrypt_object_bytes(&k, &data).err().unwrap();
        assert!(e.code() == CbxError::Truncated.code() || e.code() == CbxError::Malformed.code(), "len={len}");
    }
}

#[test]
fn header_roundtrip_bytes() {
    let h = Header::new(1_700_000_123, 1 << 20).unwrap();
    let b = h.to_bytes();
    let h2 = Header::from_bytes(&b).unwrap();
    assert_eq!(h, h2);
}

// ------------------------- vault.meta -------------------------

#[test]
fn vault_meta_json_roundtrip() {
    let (m, _k) = meta_test();
    let j = m.to_json().unwrap();
    let m2 = VaultMeta::from_json(&j).unwrap();
    assert_eq!(m, m2);
}

#[test]
fn meta_tag_is_optional_roundtrips_and_never_affects_password_verdict() {
    let (mut m, k) = meta_test();
    // Legacy / host builds omit the optional field entirely.
    assert!(!m.to_json().unwrap().contains("meta_tag"));
    m.meta_tag = Some("ks-hmac-sha256:v1:opaque-native-value".into());
    let j = m.to_json().unwrap();
    let m2 = VaultMeta::from_json(&j).unwrap();
    assert_eq!(m, m2);
    // Rust deliberately treats the tag as opaque. Correct password still unwraps
    // the same VMK; a wrong password still fails, regardless of tag presence.
    assert_eq!(m2.unlock("correct horse battery").unwrap().as_bytes(), k.as_bytes());
    assert_eq!(m2.unlock("wrong password").err().unwrap().code(), CbxError::BadPassword.code());
    m.meta_tag = Some("tampered-bogus-tag".into());
    assert_eq!(m.unlock("correct horse battery").unwrap().as_bytes(), k.as_bytes());
    assert_eq!(m.unlock("wrong password").err().unwrap().code(), CbxError::BadPassword.code());
    // A corrupt tag must never turn into an alternate unlock path.
    assert_eq!(m.unlock("tampered-bogus-tag").err().unwrap().code(), CbxError::BadPassword.code());
}

#[test]
fn duress_must_not_collide_with_main_password_and_can_be_cleared() {
    let (mut m, k) = meta_test();
    // Using the real password as duress would route every unlock to decoy.
    assert_eq!(m.set_duress("correct horse battery").err().unwrap().code(), CbxError::Policy.code());
    assert!(m.duress.is_none());
    assert_eq!(m.unlock("correct horse battery").unwrap().as_bytes(), k.as_bytes());

    m.set_duress("duress-password-8").unwrap();
    let before = m.to_json().unwrap();
    // A new main password must not equal the active duress password.
    assert_eq!(
        m.change_password("correct horse battery", "duress-password-8").err().unwrap().code(),
        CbxError::Policy.code()
    );
    // Policy failure must leave the previously valid meta state untouched.
    assert_eq!(m, VaultMeta::from_json(&before).unwrap());
    assert_eq!(m.unlock("duress-password-8").err().unwrap().code(), CbxError::Duress.code());
    assert_eq!(m.unlock("correct horse battery").unwrap().as_bytes(), k.as_bytes());

    // Disabling duress restores ordinary wrong-password semantics, keeps VMK,
    // and makes the former duress password usable as the main password later.
    m.clear_duress();
    assert!(m.duress.is_none());
    assert_eq!(m.unlock("duress-password-8").err().unwrap().code(), CbxError::BadPassword.code());
    assert_eq!(m.unlock("correct horse battery").unwrap().as_bytes(), k.as_bytes());
    m.change_password("correct horse battery", "duress-password-8").unwrap();
    assert_eq!(m.unlock("duress-password-8").unwrap().as_bytes(), k.as_bytes());
}

#[test]
fn only_create_and_the_two_unlock_paths_can_open_a_session() {
    // Architecturally, session::open_with takes a VMK plus its source-meta binding
    // (origin, vault id, slot fingerprint) - never a meta tag or Keystore result.
    // FFI must keep exactly these five call sites unless a new, explicitly reviewed
    // decrypt path is introduced (design §5.4): v1 create/unlock, recovery unlock,
    // and the two v2 paths (create_v2 / unlock_v2). Every other meta operation
    // only borrows the session VMK through `session::with_vmk`.
    let ffi_source = include_str!("../src/ffi.rs");
    assert_eq!(ffi_source.matches("session::open_with(vmk,").count(), 5);
    assert!(!ffi_source.contains("meta_tag"));
    for name in [
        "cbx_create_vault(",
        "cbx_unlock(",
        "cbx_unlock_with_recovery(",
        "cbx_create_vault_v2(",
        "cbx_unlock_v2(",
    ] {
        assert!(ffi_source.contains(name), "missing session-opening entry point {name}");
    }
    // No debug logging in the FFI layer (H / passwords must never be printed).
    assert!(!ffi_source.contains("println!"));
    assert!(!ffi_source.contains("eprintln!"));
    assert!(!ffi_source.contains("dbg!"));
}

#[test]
fn delete_password_is_distinct_and_policy_checked() {
    let (mut m, k) = meta_test();
    // Delete password must never equal the main password.
    assert_eq!(
        m.set_delete("correct horse battery").err().unwrap().code(),
        CbxError::Policy.code()
    );
    assert!(m.delete.is_none());
    m.set_delete("delete-password-8").unwrap();
    assert!(m.is_delete("delete-password-8").unwrap());
    assert_eq!(
        m.unlock("delete-password-8").err().unwrap().code(),
        CbxError::Delete.code()
    );
    // Duress and delete verifiers must not collide.
    assert_eq!(
        m.set_duress("delete-password-8").err().unwrap().code(),
        CbxError::Policy.code()
    );
    m.set_duress("duress-password-8").unwrap();
    assert_eq!(
        m.set_delete("duress-password-8").err().unwrap().code(),
        CbxError::Policy.code()
    );
    // A new main password may not become the delete password.
    assert_eq!(
        m.change_password("correct horse battery", "delete-password-8")
            .err()
            .unwrap()
            .code(),
        CbxError::Policy.code()
    );
    // Normal and duress paths still behave, and deleting the verifier only
    // removes the destructive branch (no data/key changes).
    assert_eq!(m.unlock("duress-password-8").err().unwrap().code(), CbxError::Duress.code());
    assert_eq!(m.unlock("correct horse battery").unwrap().as_bytes(), k.as_bytes());
    assert!(m.to_json().unwrap().contains("\"delete\""));
    m.clear_delete();
    assert_eq!(m.unlock("delete-password-8").err().unwrap().code(), CbxError::BadPassword.code());
    assert_eq!(m.unlock("correct horse battery").unwrap().as_bytes(), k.as_bytes());
}

#[test]
fn legacy_fail_count_tag_json_is_ignored_on_read() {
    let (m, _k) = meta_test();
    // vault.meta produced by 1.2.0 included this always-null placeholder. It is
    // not part of the new format but old files must keep parsing and unlocking.
    let legacy = m.to_json().unwrap().replacen(
        "\"fail_count\":0",
        "\"fail_count\":0,\"fail_count_tag\":null",
        1,
    );
    let parsed = VaultMeta::from_json(&legacy).unwrap();
    assert_eq!(parsed.meta_tag, None);
    assert_eq!(parsed.unlock("correct horse battery").unwrap().as_bytes(), m.unlock("correct horse battery").unwrap().as_bytes());
    assert!(!parsed.to_json().unwrap().contains("fail_count_tag"));
}

#[test]
fn vault_unlock_correct_password() {
    let (m, k) = meta_test();
    let k2 = m.unlock("correct horse battery").unwrap();
    assert_eq!(k.as_bytes(), k2.as_bytes());
}

#[test]
fn vault_unlock_wrong_password() {
    let (m, _) = meta_test();
    assert_eq!(m.unlock("wrong password").err().unwrap().code(), CbxError::BadPassword.code());
}

#[test]
fn vault_empty_password_rejected() {
    assert_eq!(create_vault("", T).err().unwrap().code(), CbxError::Meta(String::new()).code());
}

#[test]
fn vault_two_vaults_same_password_different_keys() {
    let (_, k1) = create_vault("same password 123", T).unwrap();
    let (_, k2) = create_vault("same password 123", T).unwrap();
    assert_ne!(k1.as_bytes(), k2.as_bytes());
}

#[test]
fn vault_slot_shape() {
    let (m, _) = meta_test();
    assert_eq!(hex::decode(&m.password_slot.nonce).unwrap().len(), 12);
    assert_eq!(hex::decode(&m.password_slot.ct).unwrap().len(), 48);
    assert_eq!(hex::decode(&m.argon_salt).unwrap().len(), 16);
}

#[test]
fn vault_meta_contains_no_key_material() {
    let (m, k) = meta_test();
    let j = m.to_json().unwrap();
    let vmk_hex = hex::encode(k.as_bytes());
    assert!(!j.contains(&vmk_hex));
    assert!(!j.contains("correct horse battery"));
}

#[test]
fn recovery_key_format_and_normalization() {
    let rk = generate_recovery_key().unwrap();
    assert_eq!(rk.len(), 8 * 8 + 7);
    for g in rk.split('-') {
        assert_eq!(g.len(), 8);
        assert!(g.chars().all(|c| c.is_ascii_hexdigit()));
    }
    let a = decode_recovery_key(&rk).unwrap();
    let b = decode_recovery_key(&rk.to_lowercase().replace('-', " ")).unwrap();
    assert_eq!(a, b);
    let rk2 = generate_recovery_key().unwrap();
    assert_ne!(rk, rk2);
}

#[test]
fn recovery_slot_unlock_and_wrong_key() {
    let (mut m, k) = meta_test();
    let rk = generate_recovery_key().unwrap();
    m.add_recovery_slot(&k, &rk).unwrap();
    let k2 = m.unlock_with_recovery(&rk).unwrap();
    assert_eq!(k.as_bytes(), k2.as_bytes());
    let other = generate_recovery_key().unwrap();
    assert_eq!(m.unlock_with_recovery(&other).err().unwrap().code(), CbxError::BadPassword.code());
    assert_eq!(decode_recovery_key("zzzz").err().unwrap().code(), CbxError::BadPassword.code());
}

#[test]
fn recovery_slot_absent_fails() {
    let (m, _) = meta_test();
    let rk = generate_recovery_key().unwrap();
    assert_eq!(m.unlock_with_recovery(&rk).err().unwrap().code(), CbxError::BadPassword.code());
}

#[test]
fn duress_detection_semantics() {
    let (mut m, k) = meta_test();
    m.set_duress("duress-123").unwrap();
    assert!(m.is_duress("duress-123").unwrap());
    assert!(!m.is_duress("correct horse battery").unwrap());
    assert!(!m.is_duress("other").unwrap());
    // duress short-circuits even though it is not the password
    assert_eq!(m.unlock("duress-123").err().unwrap().code(), CbxError::Duress.code());
    // real password still unlocks
    let k2 = m.unlock("correct horse battery").unwrap();
    assert_eq!(k.as_bytes(), k2.as_bytes());
    // ordinary wrong password is BadPassword, not Duress
    assert_eq!(m.unlock("nope").err().unwrap().code(), CbxError::BadPassword.code());
}

#[test]
fn duress_verifier_does_not_leak_password() {
    let (mut m, _) = meta_test();
    m.set_duress("duress-secret").unwrap();
    let j = m.to_json().unwrap();
    assert!(!j.contains("duress-secret"));
    assert!(m.duress.is_some());
}

#[test]
fn change_password_rewraps_and_keeps_objects() {
    let (mut m, k) = meta_test();
    let (ct, _) = enc(&k, b"data encrypted before password change");
    m.change_password("correct horse battery", "new stronger password!").unwrap();
    assert_eq!(m.unlock("correct horse battery").err().unwrap().code(), CbxError::BadPassword.code());
    let k2 = m.unlock("new stronger password!").unwrap();
    assert_eq!(k.as_bytes(), k2.as_bytes());
    let (_, pt) = decrypt_object_bytes(&k2, &ct).unwrap();
    assert_eq!(&pt, b"data encrypted before password change");
}

#[test]
fn slot_role_swap_fails() {
    let (mut m, k) = meta_test();
    let rk = generate_recovery_key().unwrap();
    m.add_recovery_slot(&k, &rk).unwrap();
    // Put password slot bytes into recovery slot: AAD differs -> must fail.
    m.recovery_slot = Some(m.password_slot.clone());
    let e = m.unlock_with_recovery(&rk).err().unwrap();
    assert_eq!(e.code(), CbxError::BadPassword.code());
}

#[test]
fn meta_tampered_slot_fails_unlock() {
    let (mut m, _) = meta_test();
    let mut ct = hex::decode(&m.password_slot.ct).unwrap();
    ct[0] ^= 1;
    m.password_slot.ct = hex::encode(ct);
    assert_eq!(m.unlock("correct horse battery").err().unwrap().code(), CbxError::BadPassword.code());
}

#[test]
fn meta_bad_schema_rejected() {
    let (m, _) = meta_test();
    let j = m.to_json().unwrap().replace("\"schema\":1", "\"schema\":9");
    assert_eq!(VaultMeta::from_json(&j).err().unwrap().code(), CbxError::Meta(String::new()).code());
}

#[test]
fn kdf_invalid_params_rejected() {
    let bad = KdfParams { m_kib: 0, t: 1, p: 1 };
    assert!(create_vault("password123", bad).is_err());
    let bad2 = KdfParams { m_kib: 64, t: 0, p: 1 };
    assert!(create_vault("password123", bad2).is_err());
}

#[test]
fn kdf_upper_bounds_rejected_at_every_entry() {
    use cbx_core::ffi as ffi;
    let bad = [
        KdfParams { m_kib: KdfParams::MAX_M_KIB + 1, t: 1, p: 1 },
        KdfParams { m_kib: 1024, t: KdfParams::MAX_T + 1, p: 1 },
        KdfParams { m_kib: 1024, t: 1, p: KdfParams::MAX_P + 1 },
        KdfParams { m_kib: 8, t: 1, p: 2 }, // 低于 Argon2 的 m >= 8*p 下界
        KdfParams { m_kib: 1024, t: 1, p: u32::MAX }, // 下界比较不得因 8*p 溢出而放行
        KdfParams { m_kib: 0, t: 1, p: 1 },
        KdfParams { m_kib: 1024, t: 0, p: 1 },
        KdfParams { m_kib: 1024, t: 1, p: 0 },
    ];
    for p in bad {
        let e = p.validate().expect_err("bad kdf params must be rejected");
        assert_eq!(e.code(), 3, "validate {p:?}");
        // 派生入口（argon2id_raw 内也走 validate）不得真正分配/计算。
        let e = derive_slot_key(b"pw", &[7u8; 16], p).err().expect("derive must reject");
        assert_eq!(e.code(), 3, "derive {p:?}");
        // 创建入口。
        let e = create_vault("pw", p).err().expect("create must reject");
        assert_eq!(e.code(), 3, "create {p:?}");
    }

    // 合法档位与上边界本身仍被接受（边界只做 validate，不实际派生 1 GiB）。
    for ok in [KdfParams::TEST, KdfParams::LOW, KdfParams::DEFAULT] {
        assert!(ok.validate().is_ok(), "{ok:?}");
    }
    for ok in [
        KdfParams { m_kib: KdfParams::MAX_M_KIB, t: KdfParams::MAX_T, p: KdfParams::MAX_P },
        KdfParams { m_kib: 8 * KdfParams::MAX_P, t: 1, p: KdfParams::MAX_P },
    ] {
        assert!(ok.validate().is_ok(), "{ok:?}");
    }

    // 解析入口（strict / lenient）以及所有会解析 meta 的 FFI 入口都必须先拒绝越界参数。
    let (m, _) = meta_test();
    let base = serde_json::to_value(&m).unwrap();
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    for (key, val) in [
        ("m_kib", u64::from(KdfParams::MAX_M_KIB) + 1),
        ("t", u64::from(KdfParams::MAX_T) + 1),
        ("p", u64::from(KdfParams::MAX_P) + 1),
    ] {
        let mut v = base.clone();
        v["kdf"][key] = serde_json::json!(val);
        let j = serde_json::to_string(&v).unwrap();
        let e = VaultMeta::from_json(&j).err().expect("strict parse must reject");
        assert_eq!(e.code(), 3, "strict parse {key}");
        let e = VaultMeta::from_json_lenient(&j).err().expect("lenient parse must reject");
        assert_eq!(e.code(), 3, "lenient parse {key}");
        let mut h = 0u64;
        assert_eq!(
            unsafe { ffi::cbx_unlock(j.as_ptr(), j.len(), b"pw".as_ptr(), 2, &mut h) },
            3,
            "cbx_unlock {key}"
        );
        assert_eq!(h, 0);
        assert_eq!(
            unsafe { ffi::cbx_meta_precheck_password(j.as_ptr(), j.len(), b"pw".as_ptr(), 2) },
            3,
            "cbx_meta_precheck_password {key}"
        );
        assert_eq!(
            unsafe { ffi::cbx_unlock_with_recovery(j.as_ptr(), j.len(), b"pw".as_ptr(), 2, &mut h) },
            3,
            "cbx_unlock_with_recovery {key}"
        );
        assert_eq!(h, 0);
        assert_eq!(
            unsafe {
                ffi::cbx_meta_add_recovery(0, j.as_ptr(), j.len(), b"pw".as_ptr(), 2, &mut mp, &mut ml)
            },
            3,
            "cbx_meta_add_recovery {key}"
        );
        assert_eq!(
            unsafe {
                ffi::cbx_meta_reset_password(
                    0, j.as_ptr(), j.len(), b"pw".as_ptr(), 2,
                    std::ptr::null(), 0, std::ptr::null(), 0, std::ptr::null(), 0,
                    &mut mp, &mut ml,
                )
            },
            3,
            "cbx_meta_reset_password {key}"
        );
        assert!(mp.is_null() && ml == 0, "失败调用不得产出 meta");
    }

    // 合法参数的 meta 仍可正常解析与解锁。
    let j = serde_json::to_string(&m).unwrap();
    assert!(VaultMeta::from_json(&j).is_ok());
    let mut h = 0u64;
    let pw = b"correct horse battery";
    assert_eq!(
        unsafe { ffi::cbx_unlock(j.as_ptr(), j.len(), pw.as_ptr(), pw.len(), &mut h) },
        0
    );
    assert!(h > 0);
    assert_eq!(unsafe { ffi::cbx_close(h) }, 0);
}

// ------------------------- index -------------------------

#[test]
fn index_roundtrip() {
    let k = vmk(40);
    let json = br#"{"entries":[{"id":"ent-1"}],"albums":[]}"#;
    let enc_i = encrypt_index(&k, json).unwrap();
    assert_eq!(&enc_i[0..4], b"CBXI");
    let dec = decrypt_index(&k, &enc_i).unwrap();
    assert_eq!(dec, json);
}

#[test]
fn index_wrong_vmk_fails() {
    let enc_i = encrypt_index(&vmk(41), b"{}").unwrap();
    assert_eq!(decrypt_index(&vmk(42), &enc_i).err().unwrap().code(), CbxError::Corrupted.code());
}

#[test]
fn index_tamper_fails() {
    let k = vmk(43);
    let mut enc_i = encrypt_index(&k, b"{\"a\":1}").unwrap();
    let n = enc_i.len();
    enc_i[n - 1] ^= 1;
    assert_eq!(decrypt_index(&k, &enc_i).err().unwrap().code(), CbxError::Corrupted.code());
    let mut enc2 = encrypt_index(&k, b"{\"a\":1}").unwrap();
    enc2[5] ^= 1; // nonce change
    assert_eq!(decrypt_index(&k, &enc2).err().unwrap().code(), CbxError::Corrupted.code());
}

#[test]
fn index_truncated_and_bad_magic() {
    let k = vmk(44);
    let enc_i = encrypt_index(&k, b"{}").unwrap();
    assert_eq!(decrypt_index(&k, &enc_i[..20]).err().unwrap().code(), CbxError::Truncated.code());
    let mut enc2 = enc_i.clone();
    enc2[0] = b'X';
    assert_eq!(decrypt_index(&k, &enc2).err().unwrap().code(), CbxError::Malformed.code());
}

// ------------------------- backup CBBX -------------------------

fn make_backup(entries: &[(&str, &[u8])]) -> Vec<u8> {
    let mut w = BackupWriter::new(Cursor::new(Vec::new())).unwrap();
    for (p, d) in entries {
        w.add(p, d).unwrap();
    }
    let _ = w.finish().unwrap();
    w.into_inner().into_inner()
}

#[test]
fn backup_roundtrip_basic() {
    let entries: [(&str, &[u8]); 3] = [
        ("index.enc", b"INDEXDATA"),
        ("objects/ent-1.cbox", b"OBJ1"),
        ("thumbs/th-1.cbox", b"THUMB1"),
    ];
    let bytes = make_backup(&entries);
    let mut r = BackupReader::open(Cursor::new(bytes.clone())).unwrap();
    assert_eq!(r.info().file_count, 3);
    let mut got = Vec::new();
    while let Some((p, d)) = r.next_entry().unwrap() {
        got.push((p, d));
    }
    r.finish().unwrap();
    assert_eq!(got.len(), 3);
    assert_eq!(got[0].0, "index.enc");
    assert_eq!(got[1].1, b"OBJ1");
    assert_eq!(got[2].0, "thumbs/th-1.cbox");
}

#[test]
fn backup_empty_ok() {
    let bytes = make_backup(&[]);
    assert_eq!(&bytes[0..4], b"CBBX");
    assert_eq!(&bytes[bytes.len() - 18..bytes.len() - 14], b"CBXE");
    let mut r = BackupReader::open(Cursor::new(bytes)).unwrap();
    assert!(r.next_entry().unwrap().is_none());
    r.finish().unwrap();
}

#[test]
fn backup_truncate_1_to_17_bytes_reports_truncated() {
    let bytes = make_backup(&[("a", b"hello world"), ("b", b"second entry data")]);
    for cut in 1..18 {
        let e = BackupReader::open(Cursor::new(bytes[..bytes.len() - cut].to_vec())).err().unwrap();
        assert_eq!(e.code(), CbxError::BackupTruncated.code(), "cut={cut}");
    }
}

#[test]
fn backup_truncate_half_reports_truncated() {
    let bytes = make_backup(&[("a", b"hello world"), ("b", b"second entry data"), ("c", b"third")]);
    let e = BackupReader::open(Cursor::new(bytes[..bytes.len() / 2].to_vec())).err().unwrap();
    assert_eq!(e.code(), CbxError::BackupTruncated.code());
}

#[test]
fn backup_header_count_tamper_detected() {
    let mut bytes = make_backup(&[("a", b"1234"), ("b", b"5678")]);
    bytes[6] ^= 1; // header fileCount byte
    let e = BackupReader::open(Cursor::new(bytes)).err().unwrap();
    assert_eq!(e.code(), CbxError::BackupTruncated.code());
}

#[test]
fn backup_tail_count_tamper_detected() {
    let mut bytes = make_backup(&[("a", b"1234"), ("b", b"5678")]);
    let n = bytes.len();
    bytes[n - 12] ^= 1; // tail fileCount byte (offset 6 inside tail)
    let e = BackupReader::open(Cursor::new(bytes)).err().unwrap();
    assert_eq!(e.code(), CbxError::BackupTruncated.code());
}

#[test]
fn backup_tail_magic_tamper_detected() {
    let mut bytes = make_backup(&[("a", b"1234")]);
    let n = bytes.len();
    bytes[n - 18] = b'X';
    let e = BackupReader::open(Cursor::new(bytes)).err().unwrap();
    assert_eq!(e.code(), CbxError::BackupTruncated.code());
}

#[test]
fn backup_bad_magic_detected() {
    let mut bytes = make_backup(&[("a", b"1234")]);
    bytes[0] = b'X';
    let e = BackupReader::open(Cursor::new(bytes)).err().unwrap();
    assert_eq!(e.code(), CbxError::BackupMalformed(String::new()).code());
}

#[test]
fn backup_entry_length_overflow_detected() {
    let mut bytes = make_backup(&[("a", b"1234")]);
    // item starts at 18: pathLen(2) dataLen(8)
    bytes[20..28].copy_from_slice(&(1u64 << 40).to_be_bytes());
    let mut r = BackupReader::open(Cursor::new(bytes.clone())).unwrap();
    let e = r.next_entry().err().unwrap();
    assert_eq!(e.code(), CbxError::BackupTruncated.code());
    // still openable (tail consistent), fails while walking entries
    let bytes2 = make_backup(&[("a", b"1234")]);
    assert!(BackupReader::open(Cursor::new(bytes2)).is_ok());
}

#[test]
fn backup_utf8_path_roundtrip() {
    let bytes = make_backup(&[("相簿/旅行 2026/照片 1.jpg", b"IMGDATA")]);
    let mut r = BackupReader::open(Cursor::new(bytes)).unwrap();
    let (p, d) = r.next_entry().unwrap().unwrap();
    assert_eq!(p, "相簿/旅行 2026/照片 1.jpg");
    assert_eq!(d, b"IMGDATA");
    r.finish().unwrap();
}

#[test]
fn backup_2mib_entry_roundtrip() {
    let data = vec![0x42u8; 2 * 1024 * 1024];
    let bytes = make_backup(&[("big.bin", &data)]);
    let mut r = BackupReader::open(Cursor::new(bytes)).unwrap();
    let (p, d) = r.next_entry().unwrap().unwrap();
    assert_eq!(p, "big.bin");
    assert!(d == data);
    r.finish().unwrap();
}

#[test]
fn backup_info_totals_match() {
    let bytes = make_backup(&[("a", b"123456"), ("b", b"7890")]);
    let r = BackupReader::open(Cursor::new(bytes)).unwrap();
    assert_eq!(r.info().file_count, 2);
    assert_eq!(r.info().data_bytes, 10);
    assert_eq!(r.info().version, 1);
}

#[test]
fn backup_extra_trailing_bytes_truncated() {
    let mut bytes = make_backup(&[("a", b"123456")]);
    bytes.extend_from_slice(b"extra");
    let e = BackupReader::open(Cursor::new(bytes)).err().unwrap();
    assert_eq!(e.code(), CbxError::BackupTruncated.code());
}

// ------------------------- KDF / util -------------------------

#[test]
fn kdf_is_deterministic_and_salted() {
    let salt = [9u8; 16];
    let a = derive_slot_key(b"pw", &salt, T).unwrap();
    let b = derive_slot_key(b"pw", &salt, T).unwrap();
    assert_eq!(a, b);
    let c = derive_slot_key(b"pw", &[8u8; 16], T).unwrap();
    assert_ne!(a, c);
    let d = derive_slot_key(b"pw2", &salt, T).unwrap();
    assert_ne!(a, d);
}

#[test]
fn hkdf_domain_separation() {
    let ikm = b"master key material";
    let a = hkdf32(&[1u8; 16], ikm, b"cbx/obj-kek/v1");
    let b = hkdf32(&[1u8; 16], ikm, b"cbx/index/v1");
    assert_ne!(a, b);
    let c = hkdf32(&[2u8; 16], ikm, b"cbx/obj-kek/v1");
    assert_ne!(a, c);
}

#[test]
fn ct_eq_behavior() {
    assert!(ct_eq(b"abc", b"abc"));
    assert!(!ct_eq(b"abc", b"abd"));
    assert!(!ct_eq(b"abc", b"ab"));
}

// ------------------------- session / FFI -------------------------

#[test]
fn session_lifecycle() {
    let h = session::open(vmk(50));
    // `active_count` is process-global and other tests open/close sessions in
    // parallel, so do not compare it with an earlier sample. The handle itself
    // must be usable and must stop working after close.
    assert!(session::active_count() > 0);
    let out = session::with_vmk(h, |v| Ok(v.as_bytes()[0])).unwrap();
    assert_eq!(out, 50);
    assert!(session::close(h));
    assert_eq!(session::with_vmk(h, |v| Ok(v.as_bytes()[0])).err().unwrap().code(), CbxError::BadSession.code());
    assert!(!session::close(h));
}

#[test]
fn ffi_unlock_encrypt_decrypt_roundtrip() {
    let (m, _k) = meta_test();
    let meta_json = m.to_json().unwrap();
    let handle: u64 = 0;
    let mut out_h = handle;
    let pass = b"correct horse battery";
    let rc = unsafe {
        cbx_core::ffi::cbx_unlock(
            meta_json.as_ptr(),
            meta_json.len(),
            pass.as_ptr(),
            pass.len(),
            &mut out_h,
        )
    };
    assert_eq!(rc, 0);
    assert!(out_h > 0);

    let name = b"note.txt";
    let plain = b"ffi plaintext payload";
    let mut out_ptr: *mut u8 = std::ptr::null_mut();
    let mut out_len: usize = 0;
    let rc = unsafe {
        cbx_core::ffi::cbx_encrypt_bytes(
            out_h,
            name.as_ptr(),
            name.len(),
            plain.as_ptr(),
            plain.len(),
            &mut out_ptr,
            &mut out_len,
        )
    };
    assert_eq!(rc, 0);
    let cipher = unsafe { std::slice::from_raw_parts(out_ptr, out_len) }.to_vec();
    unsafe { cbx_core::ffi::cbx_free(out_ptr, out_len) };
    assert_eq!(&cipher[0..4], b"CBOX");

    let mut dec_ptr: *mut u8 = std::ptr::null_mut();
    let mut dec_len: usize = 0;
    let rc = unsafe {
        cbx_core::ffi::cbx_decrypt_bytes(out_h, cipher.as_ptr(), cipher.len(), &mut dec_ptr, &mut dec_len)
    };
    assert_eq!(rc, 0);
    let dec = unsafe { std::slice::from_raw_parts(dec_ptr, dec_len) }.to_vec();
    unsafe { cbx_core::ffi::cbx_free(dec_ptr, dec_len) };
    assert_eq!(dec, plain);

    assert_eq!(unsafe { cbx_core::ffi::cbx_close(out_h) }, 0);
    assert_eq!(unsafe { cbx_core::ffi::cbx_close(out_h) }, CbxError::BadSession.code());
}

#[test]
fn ffi_error_codes_bad_password_and_duress() {
    let (mut m, _) = create_vault("correct horse battery", T).unwrap();
    m.set_duress("duress-123").unwrap();
    let meta_json = m.to_json().unwrap();
    let mut h = 0u64;
    let rc = unsafe {
        cbx_core::ffi::cbx_unlock(meta_json.as_ptr(), meta_json.len(), b"wrong".as_ptr(), 5, &mut h)
    };
    assert_eq!(rc, 8);
    let rc = unsafe {
        cbx_core::ffi::cbx_unlock(meta_json.as_ptr(), meta_json.len(), b"duress-123".as_ptr(), 10, &mut h)
    };
    assert_eq!(rc, 9);
    assert_eq!(h, 0);
    assert!(cbx_core::ffi::cbx_version() >= 0x0001_0000);
}

#[test]
#[ignore = "slow: 256MiB Argon2id default tier; run with --ignored --release"]
fn kdf_default_tier_256mib_works() {
    let salt = [3u8; 16];
    let a = derive_slot_key(b"pw", &salt, KdfParams::DEFAULT).unwrap();
    let b = derive_slot_key(b"pw", &salt, KdfParams::DEFAULT).unwrap();
    assert_eq!(a, b);
}

// ------------------------- M1 FFI: vault lifecycle -------------------------

fn take_buf(ptr: *mut u8, len: usize) -> Vec<u8> {
    let v = unsafe { std::slice::from_raw_parts(ptr, len).to_vec() };
    unsafe { cbx_core::ffi::cbx_free(ptr, len) };
    v
}

#[test]
fn ffi_create_vault_recovery_duress_flow() {
    use cbx_core::ffi::*;
    let pass = b"correct horse battery";
    let mut meta_ptr: *mut u8 = std::ptr::null_mut();
    let mut meta_len = 0usize;
    let mut handle = 0u64;
    let rc = unsafe {
        cbx_create_vault(pass.as_ptr(), pass.len(), 1024, 1, 1, &mut meta_ptr, &mut meta_len, &mut handle)
    };
    assert_eq!(rc, 0);
    assert!(handle > 0);
    let meta_json = String::from_utf8(unsafe { take_buf(meta_ptr, meta_len) }).unwrap();
    let meta: VaultMeta = VaultMeta::from_json(&meta_json).unwrap();
    assert_eq!(meta.kdf.m_kib, 1024);

    // recovery key generate + add slot
    let mut rk_ptr: *mut u8 = std::ptr::null_mut();
    let mut rk_len = 0usize;
    assert_eq!(unsafe { cbx_recovery_generate(&mut rk_ptr, &mut rk_len) }, 0);
    let rk = String::from_utf8(unsafe { take_buf(rk_ptr, rk_len) }).unwrap();
    assert_eq!(rk.len(), 71);

    let mut meta2_ptr: *mut u8 = std::ptr::null_mut();
    let mut meta2_len = 0usize;
    let rc = unsafe {
        cbx_meta_add_recovery(
            handle,
            meta_json.as_ptr(),
            meta_json.len(),
            rk.as_ptr(),
            rk.len(),
            &mut meta2_ptr,
            &mut meta2_len,
        )
    };
    assert_eq!(rc, 0);
    let meta2_json = String::from_utf8(unsafe { take_buf(meta2_ptr, meta2_len) }).unwrap();
    let meta2 = VaultMeta::from_json(&meta2_json).unwrap();
    assert!(meta2.recovery_slot.is_some());

    // unlock via recovery key on a fresh handle
    let mut h2 = 0u64;
    let rc = unsafe { cbx_unlock_with_recovery(meta2_json.as_ptr(), meta2_json.len(), rk.as_ptr(), rk.len(), &mut h2) };
    assert_eq!(rc, 0);
    assert!(h2 > 0);
    assert_eq!(unsafe { cbx_close(h2) }, 0);

    // set duress, then duress unlock must return code 9 and not create handle
    let duress = b"duress-123";
    let mut meta3_ptr: *mut u8 = std::ptr::null_mut();
    let mut meta3_len = 0usize;
    let rc = unsafe { cbx_meta_set_duress(meta2_json.as_ptr(), meta2_json.len(), duress.as_ptr(), duress.len(), &mut meta3_ptr, &mut meta3_len) };
    assert_eq!(rc, 0);
    let meta3_json = String::from_utf8(unsafe { take_buf(meta3_ptr, meta3_len) }).unwrap();
    let mut h3 = 0u64;
    assert_eq!(unsafe { cbx_unlock(meta3_json.as_ptr(), meta3_json.len(), duress.as_ptr(), duress.len(), &mut h3) }, 9);
    assert_eq!(h3, 0);

    // change password via FFI, then old fails / new works
    let newpw = b"brand new password 42";
    let mut meta4_ptr: *mut u8 = std::ptr::null_mut();
    let mut meta4_len = 0usize;
    let rc = unsafe {
        cbx_meta_change_password(handle, meta3_json.as_ptr(), meta3_json.len(), pass.as_ptr(), pass.len(), newpw.as_ptr(), newpw.len(), &mut meta4_ptr, &mut meta4_len)
    };
    assert_eq!(rc, 0);
    let meta4_json = String::from_utf8(unsafe { take_buf(meta4_ptr, meta4_len) }).unwrap();
    let mut h4 = 0u64;
    assert_eq!(unsafe { cbx_unlock(meta4_json.as_ptr(), meta4_json.len(), pass.as_ptr(), pass.len(), &mut h4) }, 8);
    assert_eq!(unsafe { cbx_unlock(meta4_json.as_ptr(), meta4_json.len(), newpw.as_ptr(), newpw.len(), &mut h4) }, 0);
    assert!(h4 > 0);

    assert_eq!(unsafe { cbx_close(h4) }, 0);
    assert_eq!(unsafe { cbx_close(handle) }, 0);
}

#[test]
fn ffi_index_encrypt_decrypt_roundtrip() {
    use cbx_core::ffi::*;
    let pass = b"correct horse battery";
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let mut h = 0u64;
    assert_eq!(unsafe { cbx_create_vault(pass.as_ptr(), pass.len(), 1024, 1, 1, &mut mp, &mut ml, &mut h) }, 0);
    let _meta = take_buf(mp, ml);
    let plain = br#"{"entries":[{"id":"ent-1"}]}"#;
    let mut ep: *mut u8 = std::ptr::null_mut();
    let mut el = 0usize;
    assert_eq!(unsafe { cbx_index_encrypt(h, plain.as_ptr(), plain.len(), &mut ep, &mut el) }, 0);
    let enc = take_buf(ep, el);
    // wrong handle -> error code 13
    let mut dp: *mut u8 = std::ptr::null_mut();
    let mut dl = 0usize;
    assert_eq!(unsafe { cbx_index_encrypt(h + 9999, plain.as_ptr(), plain.len(), &mut dp, &mut dl) }, 13);
    let mut p2: *mut u8 = std::ptr::null_mut();
    let mut l2 = 0usize;
    assert_eq!(unsafe { cbx_index_decrypt(h, enc.as_ptr(), enc.len(), &mut p2, &mut l2) }, 0);
    let back = take_buf(p2, l2);
    assert_eq!(back, plain);
    let mut bad = enc.clone();
    bad[8] ^= 1;
    assert_eq!(unsafe { cbx_index_decrypt(h, bad.as_ptr(), bad.len(), &mut p2, &mut l2) }, 6);
    assert_eq!(unsafe { cbx_close(h) }, 0);
}

#[test]
fn ffi_loopback_http_ranges() {
    use cbx_core::ffi::*;
    use std::io::{Read, Write};
    use std::net::TcpStream;

    let pass = b"correct horse battery";
    let mut mp: *mut u8 = std::ptr::null_mut();
    let mut ml = 0usize;
    let mut h = 0u64;
    assert_eq!(unsafe { cbx_create_vault(pass.as_ptr(), pass.len(), 1024, 1, 1, &mut mp, &mut ml, &mut h) }, 0);
    let _meta = take_buf(mp, ml);

    // 2.5 MiB object -> 3 segments
    let plain: Vec<u8> = (0..2_500_000usize).map(|i| (i % 251) as u8).collect();
    let mut cp: *mut u8 = std::ptr::null_mut();
    let mut cl = 0usize;
    assert_eq!(unsafe { cbx_encrypt_bytes(h, b"v.mp4".as_ptr(), 5, plain.as_ptr(), plain.len(), &mut cp, &mut cl) }, 0);
    let cipher = take_buf(cp, cl);
    let tmp = std::env::temp_dir().join("cbx_loopback_test.cbox");
    std::fs::write(&tmp, &cipher).unwrap();

    let mut port: u16 = 0;
    let mut tp: *mut u8 = std::ptr::null_mut();
    let mut tl = 0usize;
    let rc = unsafe { cbx_loopback_start(h, tmp.to_str().unwrap().as_ptr(), tmp.to_str().unwrap().len(), b"video/mp4".as_ptr(), 9, &mut port, &mut tp, &mut tl) };
    assert_eq!(rc, 0);
    let token = String::from_utf8(take_buf(tp, tl)).unwrap();
    assert!(port > 0 && token.len() == 32);

    // full GET（显式 Connection: close：本测试用 read_to_end 依赖服务端关闭连接；
    // 默认 keep-alive 语义见 tests/loopback.rs）
    let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
    write!(s, "GET /{token} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n").unwrap();
    let mut resp = Vec::new();
    s.read_to_end(&mut resp).unwrap();
    let split = resp.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
    let head = String::from_utf8_lossy(&resp[..split]).to_string();
    assert!(head.starts_with("HTTP/1.1 200 OK"));
    assert!(head.contains("Content-Length: 2500000"));
    assert!(head.contains("video/mp4"));
    assert_eq!(&resp[split + 4..], &plain[..]);

    // Range GET across segment boundary
    let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
    write!(s, "GET /{token} HTTP/1.1\r\nHost: x\r\nRange: bytes=1000000-1004095\r\nConnection: close\r\n\r\n").unwrap();
    let mut resp = Vec::new();
    s.read_to_end(&mut resp).unwrap();
    let split = resp.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
    let head = String::from_utf8_lossy(&resp[..split]).to_string();
    assert!(head.starts_with("HTTP/1.1 206 Partial Content"), "{head}");
    assert!(head.contains("Content-Range: bytes 1000000-1004095/2500000"));
    assert_eq!(resp.len() - split - 4, 4096);
    assert_eq!(&resp[split + 4..], &plain[1000000..1004096]);

    // wrong token -> 403
    let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
    write!(s, "GET /deadbeef HTTP/1.1\r\nHost: x\r\n\r\n").unwrap();
    let mut r = String::new();
    s.read_to_string(&mut r).unwrap();
    assert!(r.starts_with("HTTP/1.1 403"));

    // HEAD -> headers only
    let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
    write!(s, "HEAD /{token} HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n").unwrap();
    let mut r = String::new();
    s.read_to_string(&mut r).unwrap();
    assert!(r.starts_with("HTTP/1.1 200 OK") && r.contains("Content-Length: 2500000"));
    assert!(r.ends_with("\r\n\r\n"));

    assert_eq!(cbx_loopback_stop(port), 0);
    assert_eq!(cbx_loopback_stop(port), 4);
    assert_eq!(unsafe { cbx_close(h) }, 0);
    let _ = std::fs::remove_file(&tmp);
}
