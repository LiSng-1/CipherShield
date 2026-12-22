use std::fs::{self, File};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use cbx_core::backup::BackupWriter;
use cbx_core::format::{encrypt_object_bytes, Manifest};
use cbx_core::index::encrypt_index;
use cbx_core::kdf::KdfParams;
use cbx_core::vault::{create_vault, HardwareSlot};
use cbx_recover::{
    fmt_bytes, format_listing, input_policy, sanitize_file_name, BackupPackage, CancelToken,
    ExtractOptions, RecoverEvent, MANIFEST_FILE_NAME,
};

const PW: &str = "Old-A-Password-2026";
const RECOVERY: &str = "01234567-89ABCDEF-01234567-89ABCDEF-01234567-89ABCDEF-01234567-89ABCDEF";

struct Fixture {
    root: PathBuf,
    backup: PathBuf,
    photo: Vec<u8>,
    clip: Vec<u8>,
    doc: Vec<u8>,
}

impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.root);
    }
}

fn make_fixture(hardware_bound: bool) -> Fixture {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("target")
        .join("testtmp")
        .join(format!(
            "cbx_recover_test_{}_{}",
            std::process::id(),
            nanos
        ));
    fs::create_dir_all(&root).unwrap();

    let (mut meta, vmk) = create_vault(PW, KdfParams::TEST).unwrap();
    meta.add_recovery_slot(&vmk, RECOVERY).unwrap();
    let mut unbound = meta.export_unbound(&vmk, PW, None).unwrap();
    if hardware_bound {
        unbound.schema = 2;
        unbound.hardware_slot = Some(HardwareSlot {
            v: 1,
            nonce: "00112233445566778899aabb".to_string(),
            ct: "00".repeat(48),
        });
    }
    let meta_json = unbound.to_json().unwrap();

    let photo = b"fake jpeg bytes: sun, beach, 2026".to_vec();
    let clip = b"fake mp4 bytes: old clip in recycle bin".to_vec();
    let doc = b"fake doc bytes: should survive sanitized name".to_vec();
    let (obj_photo, m_photo) =
        encrypt_object_bytes(&vmk, &photo, Manifest::new("photo.jpg", "image/jpeg")).unwrap();
    let (obj_clip, m_clip) =
        encrypt_object_bytes(&vmk, &clip, Manifest::new("clip.mp4", "video/mp4")).unwrap();
    let (obj_doc, m_doc) = encrypt_object_bytes(
        &vmk,
        &doc,
        Manifest::new("report.txt", "text/plain"),
    )
    .unwrap();

    let index = serde_json::json!({
        "schema": 1,
        "entries": [
            {
                "id": "id-photo", "kind": "image", "fileName": "photo.jpg",
                "plainSize": photo.len(), "plainSha256": m_photo.plain_sha256,
                "takenAt": 1700000000123i64, "importedAt": 1700000000456i64,
                "favorite": true, "note": "旧库照片", "albumIds": ["alb1"],
                "objSalt": "00", "width": 1920, "height": 1080,
                "thumbRef": null, "recycledAt": null, "folderId": ""
            },
            {
                "id": "id-clip", "kind": "video", "fileName": "clip.mp4",
                "plainSize": clip.len(), "plainSha256": m_clip.plain_sha256,
                "takenAt": 1700000001000i64, "importedAt": 1700000002000i64,
                "favorite": false, "note": "", "albumIds": [],
                "objSalt": "00", "width": 1280, "height": 720, "durationMs": 3000,
                "thumbRef": null, "recycledAt": 1700000003000i64, "folderId": ""
            },
            {
                "id": "id-doc", "kind": "file", "fileName": "a/b:c?.txt",
                "plainSize": doc.len(), "plainSha256": m_doc.plain_sha256,
                "takenAt": 0i64, "importedAt": 0i64, "favorite": false,
                "note": "", "albumIds": [], "objSalt": "00",
                "thumbRef": null, "recycledAt": null, "folderId": "fld-work"
            },
            {
                "id": "id-doc-dup", "kind": "file", "fileName": "a_b_c_.txt",
                "plainSize": doc.len(), "plainSha256": m_doc.plain_sha256,
                "takenAt": 0i64, "importedAt": 0i64, "favorite": false,
                "note": "", "albumIds": [], "objSalt": "00",
                "thumbRef": null, "recycledAt": null, "folderId": ""
            },
            {
                "id": "id-missing", "kind": "file", "fileName": "missing.bin",
                "plainSize": 99, "plainSha256": "00",
                "takenAt": 0i64, "importedAt": 0i64, "favorite": false,
                "note": "", "albumIds": [], "objSalt": "00",
                "thumbRef": null, "recycledAt": null, "folderId": ""
            }
        ],
        "albums": [{"id": "alb1", "name": "测试相簿", "coverId": "id-photo", "order": 0}],
        // M8 虚拟文件夹（App 新增字段）：恢复工具必须照常解析，未知字段被忽略。
        "folders": [
            {"id": "fld-work", "name": "工作文件夹", "parentId": "", "createdAt": 1700000000000i64}
        ]
    })
    .to_string();
    let index_ct = encrypt_index(&vmk, index.as_bytes()).unwrap();

    let backup = root.join("X_backup.cbbx");
    let f = File::create(&backup).unwrap();
    let mut w = BackupWriter::new(f).unwrap();
    w.add("vault.meta", meta_json.as_bytes()).unwrap();
    w.add("index.enc", &index_ct).unwrap();
    w.add("objects/id-photo.cbox", &obj_photo).unwrap();
    w.add("objects/id-clip.cbox", &obj_clip).unwrap();
    w.add("objects/id-doc.cbox", &obj_doc).unwrap();
    w.add("objects/id-doc-dup.cbox", &obj_doc).unwrap();
    w.add("thumbs/id-photo.cbox", &obj_photo).unwrap();
    w.finish().unwrap();

    Fixture {
        root,
        backup,
        photo,
        clip,
        doc,
    }
}

fn read_json(path: &Path) -> serde_json::Value {
    serde_json::from_slice(&fs::read(path).unwrap()).unwrap()
}

#[test]
fn inspect_unbound_backup_reports_structure_without_password() {
    let fx = make_fixture(false);
    let pkg = BackupPackage::open(&fx.backup).unwrap();
    let s = pkg.summary();
    assert_eq!(s.file_count, 7);
    assert!(s.data_bytes > 0);
    assert_eq!(s.backup_bytes, fs::metadata(&fx.backup).unwrap().len());
    assert_eq!(s.schema, 1);
    assert!(!s.hardware_bound);
    assert!(s.has_recovery_slot);
    assert_eq!(s.kdf_m_kib, 1024);
}

#[test]
fn invalid_and_truncated_backups_are_rejected_without_output() {
    let fx = make_fixture(false);
    let not_cbbx = fx.root.join("not_cbbx.cbbx");
    fs::write(&not_cbbx, b"this is not a backup").unwrap();
    let err = BackupPackage::open(&not_cbbx).err().unwrap().to_string();
    assert!(err.contains("CBBX"), "unexpected error: {err}");

    let data = fs::read(&fx.backup).unwrap();
    let truncated = fx.root.join("truncated.cbbx");
    fs::write(&truncated, &data[..data.len() - 7]).unwrap();
    let err = BackupPackage::open(&truncated).err().unwrap().to_string();
    assert!(err.contains("CBXE") || err.contains("不完整"), "unexpected error: {err}");
}

#[test]
fn wrong_password_is_rejected_and_correct_password_lists_index() {
    let fx = make_fixture(false);
    let pkg = BackupPackage::open(&fx.backup).unwrap();
    let err = pkg.unlock_password("wrong-password").err().unwrap().to_string();
    assert!(err.contains("主密码不正确"), "unexpected error: {err}");
    assert!(pkg.unlock_password("").is_err());

    let vmk = pkg.unlock_password(PW).unwrap();
    let listing = pkg.list(&vmk).unwrap();
    assert_eq!(listing.entries.len(), 5);
    assert_eq!(listing.albums.len(), 1);
    assert_eq!(listing.albums[0].name, "测试相簿");
    assert_eq!(listing.entries[0].file_name, "photo.jpg");
    assert!(listing.entries[0].favorite);
    assert_eq!(listing.entries[0].album_ids, vec!["alb1".to_string()]);
    assert!(listing.entries[1].recycled);
    assert!(!listing.entries[4].has_object);
    assert!(listing.entries[0].has_object);
    let text = format_listing(&listing);
    assert!(text.contains("photo.jpg"));
    assert!(text.contains("回收站"));
    assert!(text.contains("对象缺失"));
    assert_eq!(fmt_bytes(2048), "2.0 KB");
}

#[test]
fn recovery_key_unlocks_and_wrong_recovery_key_is_rejected() {
    let fx = make_fixture(false);
    let pkg = BackupPackage::open(&fx.backup).unwrap();
    assert!(pkg.unlock_recovery("not-a-key").is_err());
    // Dashes/case/spaces are accepted by the core recovery-key decoder; use a dashed form.
    let key = RECOVERY.to_ascii_lowercase().replace('-', " ");
    let vmk = pkg.unlock_recovery(&key).unwrap();
    assert_eq!(pkg.list(&vmk).unwrap().entries.len(), 5);
}

#[test]
fn hardware_bound_backup_rejects_password_but_allows_recovery_key() {
    let fx = make_fixture(true);
    let pkg = BackupPackage::open(&fx.backup).unwrap();
    assert!(pkg.summary().hardware_bound);
    let err = pkg.unlock_password(PW).err().unwrap().to_string();
    assert!(err.contains("硬件绑定"), "unexpected error: {err}");
    let vmk = pkg.unlock_recovery(RECOVERY).unwrap();
    assert_eq!(pkg.list(&vmk).unwrap().entries.len(), 5);
}

#[test]
fn decrypt_restores_plaintext_files_by_kind_with_manifest() {
    let fx = make_fixture(false);
    let pkg = BackupPackage::open(&fx.backup).unwrap();
    let vmk = pkg.unlock_password(PW).unwrap();
    let out = fx.root.join("recovered");
    let mut events_started = 0usize;
    let mut events_finished = 0usize;
    let report = pkg
        .decrypt_to(&vmk, &out, &ExtractOptions::default(), &mut |ev| match ev {
            RecoverEvent::Started { .. } => events_started += 1,
            RecoverEvent::EntryFinished { .. } => events_finished += 1,
            _ => {}
        })
        .unwrap();

    assert_eq!(events_started, 1);
    assert_eq!(events_finished, 5);
    assert!(!report.cancelled);
    assert_eq!(report.recovered, 4);
    assert_eq!(report.failed, 1);
    assert_eq!(report.skipped, 0);
    assert_eq!(report.failures.len(), 1);
    assert_eq!(report.failures[0].id, "id-missing");
    assert!(report.failures[0].reason.contains("缺少对象文件"));

    assert_eq!(fs::read(out.join("图片").join("photo.jpg")).unwrap(), fx.photo);
    assert!(out.join("视频").exists() == false, "recycled video should be under 回收站");
    assert_eq!(fs::read(out.join("回收站").join("clip.mp4")).unwrap(), fx.clip);
    // Unsafe source names stay inside the output folder and collisions are resolved.
    assert_eq!(fs::read(out.join("文件").join("a_b_c_.txt")).unwrap(), fx.doc);
    assert_eq!(fs::read(out.join("文件").join("a_b_c_ (2).txt")).unwrap(), fx.doc);
    assert!(!fx.root.join("evil").exists());

    let manifest = read_json(&out.join(MANIFEST_FILE_NAME));
    assert_eq!(manifest["recovered"], 4);
    assert_eq!(manifest["failed"], 1);
    assert_eq!(manifest["albums"][0]["name"], "测试相簿");
    let files = manifest["files"].as_array().unwrap();
    assert_eq!(files.len(), 4);
    let photo = files.iter().find(|f| f["id"] == "id-photo").unwrap();
    assert_eq!(photo["saved_as"], "图片/photo.jpg");
    assert_eq!(photo["verified"], true);
    assert_eq!(photo["favorite"], true);
    assert_eq!(photo["note"], "旧库照片");
    let clip = files.iter().find(|f| f["id"] == "id-clip").unwrap();
    assert_eq!(clip["recycled"], true);
    assert_eq!(clip["saved_as"], "回收站/clip.mp4");

    // No half-written temp files remain.
    for entry in walk(&out) {
        assert!(!entry.ends_with(".cbx-part"), "leftover temp: {}", entry.display());
    }
    // Backup file itself is untouched.
    assert_eq!(pkg.summary().backup_bytes, fs::metadata(&fx.backup).unwrap().len());
}

fn walk(dir: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Ok(rd) = fs::read_dir(dir) {
        for e in rd.flatten() {
            let p = e.path();
            if p.is_dir() {
                out.extend(walk(&p));
            } else {
                out.push(p);
            }
        }
    }
    out
}

#[test]
fn exclude_recycled_skips_items_and_nonempty_output_is_rejected() {
    let fx = make_fixture(false);
    let pkg = BackupPackage::open(&fx.backup).unwrap();
    let vmk = pkg.unlock_password(PW).unwrap();
    let out = fx.root.join("recovered_no_recycle");
    let opts = ExtractOptions {
        include_recycled: false,
    };
    let report = pkg.decrypt_to(&vmk, &out, &opts, &mut |_| {}).unwrap();
    assert_eq!(report.recovered, 3);
    assert_eq!(report.failed, 1);
    assert_eq!(report.skipped, 1);
    assert!(!out.join("回收站").exists());
    assert!(!out.join("回收站").join("clip.mp4").exists());

    // Non-empty output directory must be refused (never overwrites user files).
    let before = walk(&out);
    let err = pkg.decrypt_to(&vmk, &out, &opts, &mut |_| {}).err().unwrap().to_string();
    assert!(err.contains("新建或空"), "unexpected error: {err}");
    assert_eq!(before, walk(&out));

    // A plain file as output path is rejected too.
    let file_out = fx.root.join("a_file");
    fs::write(&file_out, b"x").unwrap();
    assert!(pkg.decrypt_to(&vmk, &file_out, &opts, &mut |_| {}).is_err());
}

#[test]
fn damaged_object_fails_only_that_file_and_removes_partial_output() {
    let fx = make_fixture(false);
    // Build a second backup with the photo ciphertext altered in place.
    let damaged = fx.root.join("damaged.cbbx");
    let mut data = fs::read(&fx.backup).unwrap();
    // Flip a byte inside one encrypted object's payload area. The CBBX structure
    // stays valid, but the object's GCM authentication must fail.
    let archive = cbx_recover::Archive::open(&fx.backup).unwrap();
    let entry = archive.entry("objects/id-photo.cbox").unwrap();
    let target = (entry.offset + entry.size - 20) as usize;
    data[target] ^= 0xff;
    fs::write(&damaged, &data).unwrap();
    let pkg = BackupPackage::open(&damaged).unwrap();
    let vmk = pkg.unlock_password(PW).unwrap();
    let out = fx.root.join("recovered_damaged");
    let report = pkg.decrypt_to(&vmk, &out, &ExtractOptions::default(), &mut |_| {}).unwrap();
    assert!(report.failed >= 1);
    assert!(report.recovered < 4);
    for p in walk(&out) {
        assert!(!p.to_string_lossy().ends_with(".cbx-part"));
    }
    let manifest = read_json(&out.join(MANIFEST_FILE_NAME));
    assert!(manifest["failed"].as_u64().unwrap() >= 1);
    assert!(manifest["failures"][0]["reason"]
        .as_str()
        .unwrap()
        .contains("解密失败"));
}

#[test]
fn filename_sanitizer_blocks_traversal_and_windows_reserved_names() {
    assert_eq!(sanitize_file_name("../../evil.jpg", "id123"), "_.._evil.jpg");
    assert_eq!(sanitize_file_name("a/b\\c:d*e?.txt", "id"), "a_b_c_d_e_.txt");
    assert_eq!(sanitize_file_name("CON.txt", "id"), "_CON.txt");
    assert_eq!(sanitize_file_name("   ", "abcdefghijkl"), "未命名_abcdefgh");
    assert_eq!(sanitize_file_name("正常 照片.jpg", "id"), "正常 照片.jpg");
    let long = format!("{}.jpg", "a".repeat(400));
    assert!(sanitize_file_name(&long, "id").chars().count() <= 180);
    assert!(sanitize_file_name("..", "id").starts_with("未命名_"));
}

#[test]
fn m8_index_with_folder_fields_still_parses_and_recovers() {
    // M8 虚拟文件夹：App 索引新增 folders 数组与条目 folderId（夹具已带）。
    // 恢复工具不认识这些字段——必须忽略未知键，照常列出并恢复全部文件，
    // 且索引整体仍走同一套加密打包（decrypt_index），输出结构不变。
    let fx = make_fixture(false);
    let pkg = BackupPackage::open(&fx.backup).unwrap();
    let vmk = pkg.unlock_password(PW).unwrap();

    let listing = pkg.list(&vmk).unwrap();
    assert_eq!(listing.entries.len(), 5);
    assert_eq!(listing.albums.len(), 1);
    // folderId 被忽略：文件仍按 kind 归档，不进任何虚拟目录。
    assert_eq!(listing.entries[2].file_name, "a/b:c?.txt");
    assert_eq!(listing.entries[2].kind, "file");

    let out = fx.root.join("recovered_m8_index");
    let report = pkg
        .decrypt_to(&vmk, &out, &ExtractOptions::default(), &mut |_| {})
        .unwrap();
    assert_eq!(report.recovered, 4);
    assert_eq!(report.failed, 1);
    assert_eq!(report.failures[0].id, "id-missing");
    assert_eq!(fs::read(out.join("文件").join("a_b_c_.txt")).unwrap(), fx.doc);
    assert_eq!(fs::read(out.join("图片").join("photo.jpg")).unwrap(), fx.photo);
}

#[test]
fn untouched_empty_vault_backup_without_index_is_a_valid_zero_item_recovery() {
    let fx = make_fixture(false);
    let (mut meta, vmk) = create_vault(PW, KdfParams::TEST).unwrap();
    meta.add_recovery_slot(&vmk, RECOVERY).unwrap();
    let unbound = meta.export_unbound(&vmk, PW, None).unwrap();
    let meta_json = unbound.to_json().unwrap();
    let empty_backup = fx.root.join("empty_vault.cbbx");
    let f = File::create(&empty_backup).unwrap();
    let mut w = BackupWriter::new(f).unwrap();
    w.add("vault.meta", meta_json.as_bytes()).unwrap();
    w.finish().unwrap();

    let pkg = BackupPackage::open(&empty_backup).unwrap();
    assert_eq!(pkg.summary().file_count, 1);
    let key = pkg.unlock_password(PW).unwrap();
    assert!(pkg.list(&key).unwrap().entries.is_empty());
    let out = fx.root.join("recovered_empty");
    let report = pkg.decrypt_to(&key, &out, &ExtractOptions::default(), &mut |_| {}).unwrap();
    assert_eq!(report.recovered, 0);
    assert_eq!(report.failed, 0);
    assert_eq!(report.entries_total, 0);
    let manifest = read_json(&out.join(MANIFEST_FILE_NAME));
    assert_eq!(manifest["recovered"], 0);
    assert_eq!(manifest["files"].as_array().unwrap().len(), 0);
}

#[test]
fn gui_secret_input_preserves_spaces_and_spaced_password_unlocks_verbatim() {
    // 旧 GUI 对所有输入框 trim；口令必须原样保留，路径仍可 trim。
    assert_eq!(input_policy::secret_input("  pass word  "), "  pass word  ");
    assert_eq!(input_policy::secret_input(" leading"), " leading");
    assert_eq!(input_policy::secret_input("trailing "), "trailing ");
    assert_eq!(
        input_policy::path_input("  C:\\backup\\X.cbbx \r\n"),
        "C:\\backup\\X.cbbx"
    );
    assert_eq!(input_policy::path_input("   "), "");

    // 真正带首尾空格的主密码：App 原样保存；GUI 原样传入才能解开。
    let fx = make_fixture(false);
    let spaced = "  spaced password  ";
    let (mut meta, vmk) = create_vault(spaced, KdfParams::TEST).unwrap();
    meta.add_recovery_slot(&vmk, RECOVERY).unwrap();
    let unbound = meta.export_unbound(&vmk, spaced, None).unwrap();
    let meta_json = unbound.to_json().unwrap();
    let backup = fx.root.join("spaced_password.cbbx");
    let f = File::create(&backup).unwrap();
    let mut w = BackupWriter::new(f).unwrap();
    w.add("vault.meta", meta_json.as_bytes()).unwrap();
    w.finish().unwrap();

    let pkg = BackupPackage::open(&backup).unwrap();
    let unlocked = pkg.unlock_password(input_policy::secret_input(spaced)).unwrap();
    assert!(pkg.list(&unlocked).unwrap().entries.is_empty());
    // 对照：旧逻辑 trim 后的口令会解不开。
    assert!(pkg.unlock_password(spaced.trim()).is_err());
}

#[test]
fn cancellation_stops_at_entry_boundary_cleans_temp_and_writes_manifest() {
    let fx = make_fixture(false);
    let pkg = BackupPackage::open(&fx.backup).unwrap();
    let vmk = pkg.unlock_password(PW).unwrap();
    let out = fx.root.join("recovered_cancelled");
    let cancel = CancelToken::new();
    let cancel_on_first = cancel.clone();
    let report = pkg
        .decrypt_to_cancellable(
            &vmk,
            &out,
            &ExtractOptions::default(),
            &cancel,
            &mut |ev| {
                if let RecoverEvent::EntryFinished { index, .. } = ev {
                    // 模拟 GUI 在恢复进行中（第一个文件完成后）点击关闭。
                    if index == 1 {
                        cancel_on_first.cancel();
                    }
                }
            },
        )
        .unwrap();

    assert!(report.cancelled);
    assert_eq!(report.entries_total, 5);
    assert_eq!(report.recovered, 1);
    assert_eq!(report.failed, 0);
    assert_eq!(report.skipped, 0);
    // 只处理了第一个条目，后续条目未开始。
    assert_eq!(fs::read(out.join("图片").join("photo.jpg")).unwrap(), fx.photo);
    assert!(!out.join("回收站").exists());
    assert!(!out.join("文件").exists());
    // 没有 .cbx-part 明文半成品。
    for p in walk(&out) {
        assert!(
            !p.to_string_lossy().ends_with(".cbx-part"),
            "leftover temp: {}",
            p.display()
        );
    }
    // 恢复清单仍会写出，标记 cancelled 且只记录已完成的文件。
    let manifest = read_json(&out.join(MANIFEST_FILE_NAME));
    assert_eq!(manifest["cancelled"], true);
    assert_eq!(manifest["recovered"], 1);
    assert_eq!(manifest["failed"], 0);
    assert_eq!(manifest["files"].as_array().unwrap().len(), 1);
    assert_eq!(manifest["files"][0]["id"], "id-photo");
}

#[test]
fn pre_cancelled_recovery_writes_manifest_and_no_plaintext() {
    let fx = make_fixture(false);
    let pkg = BackupPackage::open(&fx.backup).unwrap();
    let vmk = pkg.unlock_password(PW).unwrap();
    let out = fx.root.join("recovered_precancelled");
    let cancel = CancelToken::new();
    cancel.cancel();
    let report = pkg
        .decrypt_to_cancellable(&vmk, &out, &ExtractOptions::default(), &cancel, &mut |_| {})
        .unwrap();
    assert!(report.cancelled);
    assert_eq!(report.entries_total, 5);
    assert_eq!(report.recovered, 0);
    assert_eq!(report.failed, 0);
    let files = walk(&out);
    assert_eq!(files.len(), 1, "only manifest expected: {files:?}");
    assert_eq!(
        files[0].file_name().unwrap().to_string_lossy(),
        MANIFEST_FILE_NAME
    );
    let manifest = read_json(&out.join(MANIFEST_FILE_NAME));
    assert_eq!(manifest["cancelled"], true);
    assert_eq!(manifest["recovered"], 0);
    assert_eq!(manifest["files"].as_array().unwrap().len(), 0);
}
