// Developer utility: generate a small real CBBX backup for manual end-to-end checks.
// Usage: cargo run --example make_demo -- <output.cbbx>
// Password: Old-A-Password-2026   Recovery key: 01234567-89ABCDEF-... (8 groups).

use std::fs::File;
use std::io::Write;

use cbx_core::backup::BackupWriter;
use cbx_core::format::{encrypt_object_bytes, Manifest};
use cbx_core::index::encrypt_index;
use cbx_core::kdf::KdfParams;
use cbx_core::vault::create_vault;

const PW: &str = "Old-A-Password-2026";
const RECOVERY: &str = "01234567-89ABCDEF-01234567-89ABCDEF-01234567-89ABCDEF-01234567-89ABCDEF";

fn main() {
    let out = std::env::args()
        .nth(1)
        .unwrap_or_else(|| "cbx-demo-backup.cbbx".to_string());
    let (mut meta, vmk) = create_vault(PW, KdfParams::TEST).expect("create vault");
    meta.add_recovery_slot(&vmk, RECOVERY).expect("recovery slot");
    let unbound = meta.export_unbound(&vmk, PW, None).expect("export unbound");
    let meta_json = unbound.to_json().expect("meta json");

    // Optional real JPEG for a viewable restored image.
    let photo_path = std::env::args().nth(2);
    let photo = photo_path
        .as_deref()
        .and_then(|p| std::fs::read(p).ok())
        .unwrap_or_else(|| b"demo photo bytes (not a real jpeg)".to_vec());
    let clip = b"demo video bytes for recycle bin test".to_vec();
    let doc = "这是一份旧库里的文本文件。\n独立解密工具应把它恢复为可读的 UTF-8 文本。\n".as_bytes().to_vec();

    let (obj_photo, m_photo) =
        encrypt_object_bytes(&vmk, &photo, Manifest::new("holiday.jpg", "image/jpeg")).unwrap();
    let (obj_clip, m_clip) =
        encrypt_object_bytes(&vmk, &clip, Manifest::new("old-clip.mp4", "video/mp4")).unwrap();
    let (obj_doc, m_doc) = encrypt_object_bytes(
        &vmk,
        &doc,
        Manifest::new("旧库说明.txt", "text/plain; charset=utf-8"),
    )
    .unwrap();

    let index = serde_json::json!({
        "schema": 1,
        "entries": [
            {
                "id": "demo-photo", "kind": "image", "fileName": "holiday.jpg",
                "plainSize": photo.len(), "plainSha256": m_photo.plain_sha256,
                "takenAt": 1700000000000i64, "importedAt": 1700000000100i64,
                "favorite": true, "inbox": false, "note": "旧库里的假期照片",
                "albumIds": ["alb-travel"], "objSalt": "00", "width": 0, "height": 0,
                "thumbRef": null, "recycledAt": null
            },
            {
                "id": "demo-clip", "kind": "video", "fileName": "old-clip.mp4",
                "plainSize": clip.len(), "plainSha256": m_clip.plain_sha256,
                "takenAt": 1700000000200i64, "importedAt": 1700000000300i64,
                "favorite": false, "inbox": false, "note": "", "albumIds": [],
                "objSalt": "00", "width": 0, "height": 0, "durationMs": 3000,
                "thumbRef": null, "recycledAt": 1700000000400i64
            },
            {
                "id": "demo-doc", "kind": "file", "fileName": "旧库说明.txt",
                "relPath": "notes/旧库说明.txt",
                "plainSize": doc.len(), "plainSha256": m_doc.plain_sha256,
                "takenAt": 0i64, "importedAt": 0i64, "favorite": false, "inbox": true,
                "note": "导出说明", "albumIds": [], "objSalt": "00",
                "thumbRef": null, "recycledAt": null
            }
        ],
        "albums": [{"id": "alb-travel", "name": "旅行相簿", "coverId": "demo-photo", "order": 0}]
    })
    .to_string();
    let index_ct = encrypt_index(&vmk, index.as_bytes()).unwrap();

    let mut f = File::create(&out).expect("create backup file");
    let mut w = BackupWriter::new(&mut f).expect("backup writer");
    w.add("vault.meta", meta_json.as_bytes()).unwrap();
    w.add("index.enc", &index_ct).unwrap();
    w.add("objects/demo-photo.cbox", &obj_photo).unwrap();
    w.add("objects/demo-clip.cbox", &obj_clip).unwrap();
    w.add("objects/demo-doc.cbox", &obj_doc).unwrap();
    w.finish().unwrap();
    w.into_inner().flush().unwrap();
    println!("demo backup written: {out}");
    println!("password: {PW}");
    println!("recovery key: {RECOVERY}");
    println!("files: holiday.jpg {0} bytes, old-clip.mp4 {1} bytes, 旧库说明.txt {2} bytes", photo.len(), clip.len(), doc.len());
}
