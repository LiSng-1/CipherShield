//! Property tests: roundtrips + "any single-byte tamper must fail".

use cbx_core::backup::{BackupReader, BackupWriter};
use cbx_core::format::{decrypt_object_bytes, encrypt_object_with, Manifest};
use cbx_core::index::{decrypt_index, encrypt_index};
use cbx_core::mem::Vmk;
use proptest::prelude::*;
use std::io::Cursor;

fn encrypt_small(vmk: &Vmk, plain: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    encrypt_object_with(
        vmk,
        &mut &plain[..],
        &mut out,
        Manifest::new("p.bin", "application/octet-stream"),
        1024, // 1 KiB segments to exercise multi-segment paths on small inputs
        1_700_000_000,
    )
    .unwrap();
    out
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(48))]

    #[test]
    fn prop_cbox_roundtrip(plain in prop::collection::vec(any::<u8>(), 0..5000)) {
        let k = Vmk::new([0x5Au8; 32]);
        let ct = encrypt_small(&k, &plain);
        let (_m, pt) = decrypt_object_bytes(&k, &ct).unwrap();
        prop_assert_eq!(pt, plain);
    }

    #[test]
    fn prop_cbox_any_single_byte_tamper_fails(
        plain in prop::collection::vec(any::<u8>(), 1..3000),
        pos_ratio in 0.0f64..1.0f64,
    ) {
        let k = Vmk::new([0x5Bu8; 32]);
        let ct = encrypt_small(&k, &plain);
        let pos = ((ct.len() as f64 - 1.0) * pos_ratio) as usize;
        let mut bad = ct.clone();
        bad[pos] ^= 1 << (pos % 8);
        let res = decrypt_object_bytes(&k, &bad);
        prop_assert!(res.is_err(), "tamper at byte {} of {} was not detected", pos, ct.len());
    }

    #[test]
    fn prop_backup_roundtrip(
        entries in prop::collection::vec(
            (prop::collection::vec(any::<u8>(), 1..30).prop_map(|b| hex::encode(b)), prop::collection::vec(any::<u8>(), 0..3000)),
            0..4
        )
    ) {
        let mut w = BackupWriter::new(Cursor::new(Vec::new())).unwrap();
        for (name, data) in &entries {
            w.add(name, data).unwrap();
        }
        let _ = w.finish().unwrap();
        let bytes = w.into_inner().into_inner();
        let mut r = BackupReader::open(Cursor::new(bytes)).unwrap();
        let mut got = Vec::new();
        while let Some(e) = r.next_entry().unwrap() {
            got.push(e);
        }
        r.finish().unwrap();
        prop_assert_eq!(got.len(), entries.len());
        for (i, (n, d)) in entries.iter().enumerate() {
            prop_assert_eq!(&got[i].0, n);
            prop_assert_eq!(&got[i].1, d);
        }
    }

    #[test]
    fn prop_index_roundtrip(data in prop::collection::vec(any::<u8>(), 0..4000)) {
        let k = Vmk::new([0x5Cu8; 32]);
        let ct = encrypt_index(&k, &data).unwrap();
        let pt = decrypt_index(&k, &ct).unwrap();
        prop_assert_eq!(pt, data);
    }

    #[test]
    fn prop_index_any_single_byte_tamper_fails(
        data in prop::collection::vec(any::<u8>(), 1..2000),
        pos_ratio in 0.0f64..1.0f64,
    ) {
        let k = Vmk::new([0x5Du8; 32]);
        let ct = encrypt_index(&k, &data).unwrap();
        let pos = ((ct.len() as f64 - 1.0) * pos_ratio) as usize;
        let mut bad = ct.clone();
        bad[pos] ^= 0x80;
        if bad[pos] == ct[pos] { bad[pos] ^= 1; }
        prop_assert!(decrypt_index(&k, &bad).is_err(), "tamper at {} undetected", pos);
    }
}
