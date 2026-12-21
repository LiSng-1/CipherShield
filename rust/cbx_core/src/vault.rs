//! vault.meta (plaintext side, contains no usable secrets) + vault operations.
//!
//! Key hierarchy (v1: legacy vaults and the recovery slot of every vault):
//!   password --Argon2id(salt)--> master --HKDF("cbx/slot-key/v1")--> slot KEK
//!   slot = AES-256-GCM(KEK, nonce, VMK, AAD = "cbx/vault/password-slot" | ".../recovery-slot")
//!   VMK is a random 32-byte key generated at vault creation; only ever unwrapped
//!   from a slot.
//!
//! Key hierarchy (v2: hardware-bound password slot, design §3.3):
//!   master = Argon2id(password, argon_salt, kdf)
//!   KEK_v2 = HKDF-SHA256(salt="cbx/vault/v2", ikm=master[32] || H[32], info="cbx/slot-key/v2")
//!   password_slot = AES-256-GCM(KEK_v2, nonce, VMK,
//!                                AAD = "cbx/vault/password-slot/v2:" || vault_id)
//!   H is a 32-byte hardware secret that exists on disk only wrapped by a
//!   non-exportable Android Keystore key (`hardware_slot`). Rust treats that
//!   slot as opaque bytes and never reads `meta_tag`.
//!
//! Parser layering (design §4.3): password / write paths use [`VaultMeta::from_json`]
//! (strict: schema 1/2 plus v2 marker and hardware-slot consistency); recovery /
//! shortcut / maintenance paths use [`VaultMeta::from_json_lenient`] so a damaged
//! hardware slot can never block the delete/duress escape hatches or the recovery key.

use crate::error::{CbxError, Result};
use crate::kdf::{argon2id_raw, derive_slot_key, derive_slot_key_v2, KdfParams};
use crate::mem::{wipe, Vmk};
use crate::util::{ct_eq, random_array};
use aes_gcm::aead::{Aead, Payload};
use aes_gcm::{Aes256Gcm, KeyInit, Nonce};
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

/// Legacy schema: v1 password slot + recovery slot (still what `create_vault` writes).
pub const META_SCHEMA_V1: u32 = 1;
/// Hardware-bound schema: v2 password slot + `hardware_slot`; recovery slot unchanged.
pub const META_SCHEMA_V2: u32 = 2;
/// Backwards-compatible alias for the v1 schema constant.
pub const META_SCHEMA: u32 = META_SCHEMA_V1;
pub const HARDWARE_SLOT_VERSION: u32 = 1;
/// v2 vault ids start with this prefix (anti-downgrade marker, design §4.4).
pub const VAULT_ID_V2_PREFIX: &str = "v2-";

const AAD_PASSWORD: &[u8] = b"cbx/vault/password-slot";
const AAD_RECOVERY: &[u8] = b"cbx/vault/recovery-slot";
/// v2 password-slot AAD prefix; the vault id (UTF-8) is appended with no separator.
pub const AAD_PASSWORD_V2_PREFIX: &str = "cbx/vault/password-slot/v2:";

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct KdfParamsJson {
    pub m_kib: u32,
    pub t: u32,
    pub p: u32,
}

impl From<KdfParams> for KdfParamsJson {
    fn from(k: KdfParams) -> Self {
        Self { m_kib: k.m_kib, t: k.t, p: k.p }
    }
}
impl From<KdfParamsJson> for KdfParams {
    fn from(k: KdfParamsJson) -> Self {
        Self { m_kib: k.m_kib, t: k.t, p: k.p }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct SealedSlot {
    /// 12-byte GCM nonce, hex
    pub nonce: String,
    /// 32-byte wrapped VMK + 16-byte tag, hex (48 bytes total)
    pub ct: String,
}

/// Opaque Android Keystore slot wrapping the 32-byte hardware secret `H`.
///
/// `ct = AES-256-GCM(alias_key, nonce, H[32], AAD = "cbx/vault/hardware-slot/v1:" || vault_id)`
/// is produced and unwrapped by the Kotlin layer; Rust only validates its shape.
/// It never contains `H` in plaintext and is never parsed as key material here.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct HardwareSlot {
    /// Format version; only `1` is accepted.
    pub v: u32,
    /// Keystore-generated 12-byte GCM IV, hex (24 chars).
    pub nonce: String,
    /// Wrapped `H` (32B) + GCM tag (16B), hex (96 chars).
    pub ct: String,
}

impl HardwareSlot {
    /// Structural validation only; Rust cannot (and must not) decrypt this slot.
    pub fn validate(&self) -> Result<()> {
        if self.v != HARDWARE_SLOT_VERSION {
            return Err(CbxError::Meta(format!("unsupported hardware_slot version {}", self.v)));
        }
        let nonce = hex::decode(&self.nonce)
            .map_err(|_| CbxError::Meta("bad hardware_slot nonce hex".into()))?;
        if nonce.len() != 12 {
            return Err(CbxError::Meta("bad hardware_slot nonce length".into()));
        }
        let ct = hex::decode(&self.ct)
            .map_err(|_| CbxError::Meta("bad hardware_slot ct hex".into()))?;
        if ct.len() != 48 {
            return Err(CbxError::Meta("bad hardware_slot ct length".into()));
        }
        Ok(())
    }

    /// Parses a `hardware_slot` JSON object (`{"v":1,"nonce":"<24 hex>","ct":"<96 hex>"}`)
    /// and validates its shape.
    pub fn from_json(s: &str) -> Result<Self> {
        let hw: HardwareSlot = serde_json::from_str(s)
            .map_err(|e| CbxError::Meta(format!("bad hardware_slot json: {e}")))?;
        hw.validate()?;
        Ok(hw)
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct DuressVerifier {
    pub argon_salt: String,
    /// Argon2id(duress_password, salt, meta.kdf) output, hex
    pub hash: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct VaultMeta {
    pub schema: u32,
    pub vault_id: String,
    pub kdf: KdfParamsJson,
    pub argon_salt: String,
    /// v2 only: Keystore-wrapped hardware secret. Skipped for v1 so legacy JSON
    /// stays byte-for-byte identical.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub hardware_slot: Option<HardwareSlot>,
    pub password_slot: SealedSlot,
    pub recovery_slot: Option<SealedSlot>,
    pub recovery_salt: Option<String>,
    pub duress: Option<DuressVerifier>,
    /// 删除密码 verifier：命中后由客户端执行全量销毁（真实库/备份/日志）。
    /// 与 duress 互斥，且都不得与主密码相同；旧库无此字段时默认 None。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub delete: Option<DuressVerifier>,
    pub fail_count: u32,
    /// Optional Android Keystore HMAC tag over the canonical metadata (produced
    /// and verified by the app's native integrity layer). The Rust core never
    /// consults it when unwrapping a slot: the password/recovery GCM tag remains
    /// the only decryption check.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub meta_tag: Option<String>,
}

/// Result of the pure-password shortcut predicate ([`VaultMeta::precheck`]).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LockShortcut {
    /// Candidate matched the delete-password verifier: the caller must destroy the vault.
    Delete,
    /// Candidate matched the duress verifier: the caller opens the decoy vault.
    Duress,
}

/// True when `id` carries the v2 anti-downgrade prefix (`v2-`). Only the prefix
/// is checked here; creation/migration/reset additionally require
/// [`validate_v2_vault_id`].
pub fn is_v2_vault_id(id: &str) -> bool {
    id.starts_with(VAULT_ID_V2_PREFIX)
}

/// v2 vault ids are exactly `v2-` + 16 lowercase hex chars (19 bytes).
pub fn validate_v2_vault_id(id: &str) -> Result<()> {
    let Some(rest) = id.strip_prefix(VAULT_ID_V2_PREFIX) else {
        return Err(CbxError::Meta("vault_id must start with v2-".into()));
    };
    let ok = rest.len() == 16
        && rest.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b));
    if !ok {
        return Err(CbxError::Meta("v2 vault_id must be v2- followed by 16 lowercase hex".into()));
    }
    Ok(())
}

/// Fresh `v2-<16 lowercase hex>` vault id from the OS CSPRNG.
pub fn generate_vault_id_v2() -> Result<String> {
    Ok(format!("v2-{}", random_hex::<8>()?))
}

/// Backup-only vault id for the hardware-unbound meta variant: `v2-<16 hex>` is
/// mapped to `v-<16 hex>` (the hex core is kept so a backup stays traceable to
/// the vault it came from); any other id is returned unchanged. The unbound meta
/// is a plain v1-shaped meta, so it must not carry the `v2-` anti-downgrade
/// marker (strict parse would reject it).
pub fn unbound_vault_id(id: &str) -> String {
    match id.strip_prefix(VAULT_ID_V2_PREFIX) {
        Some(rest) => format!("v-{rest}"),
        None => id.to_string(),
    }
}

/// v2 password-slot AAD: `"cbx/vault/password-slot/v2:" || vault_id` (UTF-8).
pub fn aad_password_v2(vault_id: &str) -> Vec<u8> {
    let mut aad = Vec::with_capacity(AAD_PASSWORD_V2_PREFIX.len() + vault_id.len());
    aad.extend_from_slice(AAD_PASSWORD_V2_PREFIX.as_bytes());
    aad.extend_from_slice(vault_id.as_bytes());
    aad
}

fn seal_with_kek(vmk: &Vmk, kek: &[u8; 32], aad: &[u8]) -> Result<SealedSlot> {
    let cipher = Aes256Gcm::new_from_slice(kek).map_err(|_| CbxError::Corrupted)?;
    let nonce = random_array::<12>()?;
    let ct = cipher
        .encrypt(Nonce::from_slice(&nonce), Payload { msg: vmk.as_bytes(), aad })
        .map_err(|_| CbxError::Corrupted)?;
    Ok(SealedSlot { nonce: hex::encode(nonce), ct: hex::encode(ct) })
}

fn seal(vmk: &Vmk, salt: &[u8; 16], secret: &[u8], kdf: KdfParams, aad: &[u8]) -> Result<SealedSlot> {
    let mut kek = derive_slot_key(secret, salt, kdf)?;
    let res = seal_with_kek(vmk, &kek, aad);
    wipe(&mut kek);
    res
}

fn decode_slot(slot: &SealedSlot) -> Result<([u8; 12], Vec<u8>)> {
    let nonce = hex::decode(&slot.nonce).map_err(|_| CbxError::BadPassword)?;
    let ct = hex::decode(&slot.ct).map_err(|_| CbxError::BadPassword)?;
    if nonce.len() != 12 || ct.len() != 48 {
        return Err(CbxError::BadPassword);
    }
    let mut nonce_arr = [0u8; 12];
    nonce_arr.copy_from_slice(&nonce);
    Ok((nonce_arr, ct))
}

fn decrypt_vmk(kek: &[u8; 32], nonce: &[u8; 12], ct: &[u8], aad: &[u8]) -> Result<Vmk> {
    let cipher = Aes256Gcm::new_from_slice(kek).map_err(|_| CbxError::BadPassword)?;
    // 解出的明文即 VMK：用 Zeroizing 托管，长度不符提前返回或函数结束时都清零。
    let vmk_bytes = Zeroizing::new(
        cipher
            .decrypt(Nonce::from_slice(nonce), Payload { msg: ct, aad })
            .map_err(|_| CbxError::BadPassword)?,
    );
    if vmk_bytes.len() != 32 {
        return Err(CbxError::BadPassword);
    }
    let mut arr = [0u8; 32];
    arr.copy_from_slice(&vmk_bytes);
    let vmk = Vmk::new(arr);
    wipe(&mut arr);
    Ok(vmk)
}

fn decode_slot_salt(salt_hex: &str) -> Result<[u8; 16]> {
    let salt = hex::decode(salt_hex).map_err(|_| CbxError::Meta("bad salt hex".into()))?;
    if salt.len() != 16 {
        return Err(CbxError::Meta("bad salt length".into()));
    }
    let mut arr = [0u8; 16];
    arr.copy_from_slice(&salt);
    Ok(arr)
}

/// v1 slot open: `master = Argon2id(secret, salt)`, `KEK = HKDF-v1(master)`.
fn open_slot(slot: &SealedSlot, salt_hex: &str, secret: &[u8], kdf: KdfParams, aad: &[u8]) -> Result<Vmk> {
    let salt_arr = decode_slot_salt(salt_hex)?;
    let (nonce, ct) = decode_slot(slot)?;
    let mut kek = derive_slot_key(secret, &salt_arr, kdf)?;
    let res = decrypt_vmk(&kek, &nonce, &ct, aad);
    wipe(&mut kek);
    res
}

/// v2 slot open: `master = Argon2id(password, salt)`,
/// `KEK = HKDF-SHA256("cbx/vault/v2", master || H, "cbx/slot-key/v2")`.
/// Any mismatch (wrong password, wrong H, wrong vault_id/AAD) is `BadPassword`.
fn open_slot_v2(
    slot: &SealedSlot,
    salt_hex: &str,
    password: &str,
    kdf: KdfParams,
    h: &[u8; 32],
    aad: &[u8],
) -> Result<Vmk> {
    let salt_arr = decode_slot_salt(salt_hex)?;
    let (nonce, ct) = decode_slot(slot)?;
    let mut master = argon2id_raw(password.as_bytes(), &salt_arr, kdf)?;
    let mut kek = derive_slot_key_v2(&master, h);
    wipe(&mut master);
    let res = decrypt_vmk(&kek, &nonce, &ct, aad);
    wipe(&mut kek);
    res
}

/// v2 slot seal with a fresh random 12-byte nonce.
fn seal_v2(
    vmk: &Vmk,
    salt: &[u8; 16],
    password: &str,
    kdf: KdfParams,
    h: &[u8; 32],
    aad: &[u8],
) -> Result<SealedSlot> {
    let mut master = argon2id_raw(password.as_bytes(), salt, kdf)?;
    let mut kek = derive_slot_key_v2(&master, h);
    wipe(&mut master);
    let res = seal_with_kek(vmk, &kek, aad);
    wipe(&mut kek);
    res
}

fn random_hex<const N: usize>() -> Result<String> {
    Ok(hex::encode(random_array::<N>()?))
}

/// Creates a fresh legacy v1 vault meta + random VMK. `cbx_create_vault` and the
/// decoy vault keep using this; v2 creation goes through [`create_vault_v2`].
pub fn create_vault(password: &str, kdf: KdfParams) -> Result<(VaultMeta, Vmk)> {
    if password.is_empty() {
        return Err(CbxError::Meta("empty password".into()));
    }
    kdf.validate()?;
    let vmk = Vmk::new(random_array::<32>()?);
    let salt = random_array::<16>()?;
    let slot = seal(&vmk, &salt, password.as_bytes(), kdf, AAD_PASSWORD)?;
    let meta = VaultMeta {
        schema: META_SCHEMA_V1,
        vault_id: format!("v-{}", random_hex::<8>()?),
        kdf: kdf.into(),
        argon_salt: hex::encode(salt),
        hardware_slot: None,
        password_slot: slot,
        recovery_slot: None,
        recovery_salt: None,
        duress: None,
        delete: None,
        fail_count: 0,
        meta_tag: None,
    };
    Ok((meta, vmk))
}

/// Creates a fresh hardware-bound v2 vault meta + random VMK (no recovery slot;
/// the caller adds it with `add_recovery_slot` on the returned handle).
///
/// `hardware_slot` must be the Keystore wrapper of `h` bound to `vault_id`; the
/// binding itself is produced by the native layer and cannot be checked here,
/// but every shape/format rule is enforced. `vault_id` must be `v2-` + 16 lowercase hex.
pub fn create_vault_v2(
    password: &str,
    kdf: KdfParams,
    vault_id: &str,
    h: &[u8; 32],
    hardware_slot: HardwareSlot,
) -> Result<(VaultMeta, Vmk)> {
    if password.is_empty() {
        return Err(CbxError::Meta("empty password".into()));
    }
    kdf.validate()?;
    validate_v2_vault_id(vault_id)?;
    hardware_slot.validate()?;
    let vmk = Vmk::new(random_array::<32>()?);
    let salt = random_array::<16>()?;
    let slot = seal_v2(&vmk, &salt, password, kdf, h, &aad_password_v2(vault_id))?;
    let meta = VaultMeta {
        schema: META_SCHEMA_V2,
        vault_id: vault_id.to_string(),
        kdf: kdf.into(),
        argon_salt: hex::encode(salt),
        hardware_slot: Some(hardware_slot),
        password_slot: slot,
        recovery_slot: None,
        recovery_salt: None,
        duress: None,
        delete: None,
        fail_count: 0,
        meta_tag: None,
    };
    Ok((meta, vmk))
}

fn ct_eq_hex(a: &str, b: &str) -> bool {
    ct_eq(a.as_bytes(), b.as_bytes())
}

impl VaultMeta {
    pub fn kdf_params(&self) -> KdfParams {
        self.kdf.clone().into()
    }

    pub fn to_json(&self) -> Result<String> {
        Ok(serde_json::to_string(self)?)
    }

    /// Strict parser used by every password / write path (design §4.3):
    /// - `schema` must be 1 or 2;
    /// - `schema == 1` must not carry `hardware_slot` and must not use a `v2-` vault id;
    /// - `schema == 2` requires a `v2-` vault id and a structurally valid `hardware_slot`.
    pub fn from_json(s: &str) -> Result<Self> {
        let m: VaultMeta = serde_json::from_str(s).map_err(|e| CbxError::Meta(e.to_string()))?;
        // 解析入口即拒绝越界 KDF 参数（防离线 meta 篡改造成内存/CPU 拒绝服务）。
        m.kdf_params().validate()?;
        m.validate_strict()?;
        Ok(m)
    }

    /// Lenient parser for recovery / shortcut / maintenance paths: serde must
    /// succeed and `schema` must be 1 or 2. The v2 marker and the hardware-slot
    /// shape are deliberately NOT checked here, so a damaged hardware slot can
    /// never block delete/duress (`precheck`) or the recovery key. KDF bounds
    /// are still enforced: every unlock path would have to run them anyway.
    pub fn from_json_lenient(s: &str) -> Result<Self> {
        let m: VaultMeta = serde_json::from_str(s).map_err(|e| CbxError::Meta(e.to_string()))?;
        if m.schema != META_SCHEMA_V1 && m.schema != META_SCHEMA_V2 {
            return Err(CbxError::Meta(format!("unsupported schema {}", m.schema)));
        }
        m.kdf_params().validate()?;
        Ok(m)
    }

    /// 会话来源槽位指纹：SHA-256(域分隔 || 盐 || 槽位 nonce/ct)。
    /// 只用于把一次会话绑定到它解封 VMK 的那个 `vault.meta` 槽位（不落盘）：
    /// 目标 meta 仍含同一槽位，就说明其中的 VMK 正是该会话持有的 VMK。
    /// 指纹不含 `vault_id`：旧版 v1 可能没有 `vault_id`，同一密封槽本身即可
    /// 唯一证明 VMK 归属（盐/域分隔避免跨 v1/v2 密码槽混用）。
    /// `origin` 决定取密码槽还是恢复槽。
    pub fn slot_fingerprint(&self, origin: crate::session::Origin) -> Option<[u8; 32]> {
        use sha2::{Digest, Sha256};
        let v2_password = self.schema == META_SCHEMA_V2
            || self.hardware_slot.is_some()
            || is_v2_vault_id(&self.vault_id);
        let (slot, salt, domain): (&SealedSlot, &str, &[u8]) = match origin {
            crate::session::Origin::Recovery => (
                self.recovery_slot.as_ref()?,
                self.recovery_salt.as_deref()?,
                b"cbx/vault/session-pin/recovery/v1",
            ),
            crate::session::Origin::Password if v2_password => (
                &self.password_slot,
                self.argon_salt.as_str(),
                b"cbx/vault/session-pin/password-v2/v1",
            ),
            crate::session::Origin::Password => (
                &self.password_slot,
                self.argon_salt.as_str(),
                b"cbx/vault/session-pin/password/v1",
            ),
        };
        let mut h = Sha256::new();
        h.update(domain);
        for part in [
            salt.as_bytes(),
            slot.nonce.as_bytes(),
            slot.ct.as_bytes(),
        ] {
            h.update((part.len() as u64).to_be_bytes());
            h.update(part);
        }
        Some(h.finalize().into())
    }

    fn validate_strict(&self) -> Result<()> {
        match self.schema {
            META_SCHEMA_V1 => {
                if self.hardware_slot.is_some() {
                    return Err(CbxError::Meta("schema 1 meta must not carry hardware_slot".into()));
                }
                if is_v2_vault_id(&self.vault_id) {
                    return Err(CbxError::Meta("schema 1 meta must not use a v2 vault_id".into()));
                }
            }
            META_SCHEMA_V2 => {
                if !is_v2_vault_id(&self.vault_id) {
                    return Err(CbxError::Meta("schema 2 meta requires a v2 vault_id".into()));
                }
                let slot = self
                    .hardware_slot
                    .as_ref()
                    .ok_or_else(|| CbxError::Meta("missing hardware_slot".into()))?;
                slot.validate()?;
            }
            other => return Err(CbxError::Meta(format!("unsupported schema {}", other))),
        }
        Ok(())
    }

    /// Guard for v1-only operations: a schema-2 meta is always
    /// `HardwareRequired` (17) and is never probed with the v1 KEK.
    pub fn validate_v1(&self) -> Result<()> {
        match self.schema {
            META_SCHEMA_V1 => {
                if self.hardware_slot.is_some() {
                    return Err(CbxError::Meta("schema 1 meta must not carry hardware_slot".into()));
                }
                if is_v2_vault_id(&self.vault_id) {
                    return Err(CbxError::Meta("schema 1 meta must not use a v2 vault_id".into()));
                }
                Ok(())
            }
            META_SCHEMA_V2 => Err(CbxError::HardwareRequired),
            other => Err(CbxError::Meta(format!("unsupported schema {}", other))),
        }
    }

    /// Guard for `enable_hardware`: only a plain v1 meta may be migrated. An
    /// already hardware-bound (or v2-marked) meta is a structural `Meta` error.
    pub fn require_v1_for_migration(&self) -> Result<()> {
        if self.schema != META_SCHEMA_V1 {
            return Err(CbxError::Meta("already hardware-bound".into()));
        }
        if self.hardware_slot.is_some() || is_v2_vault_id(&self.vault_id) {
            return Err(CbxError::Meta("v2-marked vault meta".into()));
        }
        Ok(())
    }

    /// Resolves the hardware slot of a schema-2 meta and validates its shape.
    /// A v1 meta is not hardware-bound: every v2-only operation rejects it with
    /// `Meta` (structural mismatch), never with `HardwareRequired`.
    pub fn require_v2_hw(&self) -> Result<&HardwareSlot> {
        if self.schema != META_SCHEMA_V2 {
            return Err(CbxError::Meta(format!("schema {} is not hardware-bound", self.schema)));
        }
        let slot = self
            .hardware_slot
            .as_ref()
            .ok_or_else(|| CbxError::Meta("missing hardware_slot".into()))?;
        slot.validate()?;
        Ok(slot)
    }

    fn verifier_matches(
        verifier: &Option<DuressVerifier>,
        password: &str,
        kdf: KdfParams,
    ) -> Result<bool> {
        let Some(d) = verifier else { return Ok(false) };
        let salt = hex::decode(&d.argon_salt).map_err(|_| CbxError::Meta("bad duress salt".into()))?;
        let mut raw = crate::kdf::argon2id_raw(password.as_bytes(), &salt, kdf)?;
        let computed = hex::encode(raw);
        wipe(&mut raw);
        Ok(ct_eq_hex(&computed, &d.hash))
    }

    /// Constant-time duress check against the stored verifier.
    pub fn is_duress(&self, password: &str) -> Result<bool> {
        Self::verifier_matches(&self.duress, password, self.kdf_params())
    }

    /// Constant-time delete-password check; hitting it must never open a session.
    pub fn is_delete(&self, password: &str) -> Result<bool> {
        Self::verifier_matches(&self.delete, password, self.kdf_params())
    }

    /// Pure-password shortcut predicate: delete → duress → none. Uses only
    /// `kdf`, `duress` and `delete`; never touches the password/recovery/hardware
    /// slots, so it works for v1 and v2 (and with a damaged hardware slot) and
    /// needs no H / Keystore call. `None` does NOT mean the password is correct.
    pub fn precheck(&self, password: &str) -> Result<Option<LockShortcut>> {
        if self.schema != META_SCHEMA_V1 && self.schema != META_SCHEMA_V2 {
            return Err(CbxError::Meta(format!("unsupported schema {}", self.schema)));
        }
        if self.is_delete(password)? {
            return Ok(Some(LockShortcut::Delete));
        }
        if self.is_duress(password)? {
            return Ok(Some(LockShortcut::Duress));
        }
        Ok(None)
    }

    /// Unlock a legacy v1 vault with the main password. Delete / duress are
    /// checked first and short-circuit; a v2 meta is rejected with 17 before any
    /// slot is touched.
    pub fn unlock(&self, password: &str) -> Result<Vmk> {
        self.validate_v1()?;
        if self.is_delete(password)? {
            return Err(CbxError::Delete);
        }
        if self.is_duress(password)? {
            return Err(CbxError::Duress);
        }
        open_slot(&self.password_slot, &self.argon_salt, password.as_bytes(), self.kdf_params(), AAD_PASSWORD)
    }

    /// Unlock a v2 vault with password + hardware secret. Only the v2 password
    /// slot is evaluated here: duress/delete are NOT re-checked (the caller must
    /// run [`VaultMeta::precheck`] first), so a duress/delete password simply
    /// yields `BadPassword` and never opens a session.
    pub fn unlock_v2(&self, password: &str, h: &[u8; 32]) -> Result<Vmk> {
        let _slot = self.require_v2_hw()?;
        open_slot_v2(
            &self.password_slot,
            &self.argon_salt,
            password,
            self.kdf_params(),
            h,
            &aad_password_v2(&self.vault_id),
        )
    }

    /// Recovery slot is format-identical for v1 and v2 and never depends on H.
    pub fn unlock_with_recovery(&self, recovery_key: &str) -> Result<Vmk> {
        let slot = self.recovery_slot.as_ref().ok_or(CbxError::BadPassword)?;
        let salt = self.recovery_salt.as_ref().ok_or(CbxError::BadPassword)?;
        let mut key_bytes = decode_recovery_key(recovery_key)?;
        let res = open_slot(slot, salt, &key_bytes, self.kdf_params(), AAD_RECOVERY);
        wipe(&mut key_bytes);
        res
    }

    /// Adds (or replaces) the recovery-key slot wrapping the same VMK.
    pub fn add_recovery_slot(&mut self, vmk: &Vmk, recovery_key: &str) -> Result<()> {
        let key_bytes = decode_recovery_key(recovery_key)?;
        let salt = random_array::<16>()?;
        let slot = seal(vmk, &salt, &key_bytes, self.kdf_params(), AAD_RECOVERY)?;
        self.recovery_salt = Some(hex::encode(salt));
        self.recovery_slot = Some(slot);
        Ok(())
    }

    /// Sets the duress password verifier (v1 only; v2 uses [`Self::set_duress_v2`]).
    pub fn set_duress(&mut self, duress_password: &str) -> Result<()> {
        self.validate_v1()?;
        if duress_password.is_empty() {
            return Err(CbxError::Meta("empty duress password".into()));
        }
        if self.is_delete(duress_password)? {
            return Err(CbxError::Policy);
        }
        // A duress password equal to the main password would make `unlock`
        // take the duress branch even for the real password and permanently
        // hide the real vault. Verify against the password slot before saving.
        if open_slot(
            &self.password_slot,
            &self.argon_salt,
            duress_password.as_bytes(),
            self.kdf_params(),
            AAD_PASSWORD,
        )
        .is_ok()
        {
            return Err(CbxError::Policy);
        }
        let salt = random_array::<16>()?;
        let mut raw = crate::kdf::argon2id_raw(duress_password.as_bytes(), &salt, self.kdf_params())?;
        let hash = hex::encode(raw);
        wipe(&mut raw);
        self.duress = Some(DuressVerifier { argon_salt: hex::encode(salt), hash });
        Ok(())
    }

    /// v2 duress verifier. Same as [`Self::set_duress`] except the "candidate
    /// must not open the password slot" check is evaluated against the v2 slot
    /// with the real hardware secret `h`.
    pub fn set_duress_v2(&mut self, duress_password: &str, h: &[u8; 32]) -> Result<()> {
        let _ = self.require_v2_hw()?;
        if duress_password.is_empty() {
            return Err(CbxError::Meta("empty duress password".into()));
        }
        if self.is_delete(duress_password)? {
            return Err(CbxError::Policy);
        }
        let opens_main = open_slot_v2(
            &self.password_slot,
            &self.argon_salt,
            duress_password,
            self.kdf_params(),
            h,
            &aad_password_v2(&self.vault_id),
        )
        .is_ok();
        if opens_main {
            return Err(CbxError::Policy);
        }
        let salt = random_array::<16>()?;
        let mut raw = argon2id_raw(duress_password.as_bytes(), &salt, self.kdf_params())?;
        let hash = hex::encode(raw);
        wipe(&mut raw);
        self.duress = Some(DuressVerifier { argon_salt: hex::encode(salt), hash });
        Ok(())
    }

    /// Removes the duress verifier without touching the main/recovery slots, the
    /// hardware slot or the VMK. Works for v1 and v2 (no H needed).
    pub fn clear_duress(&mut self) {
        self.duress = None;
    }

    /// 设置/更新删除密码 verifier（v1 only；v2 用 [`Self::set_delete_v2`]）。
    pub fn set_delete(&mut self, delete_password: &str) -> Result<()> {
        self.validate_v1()?;
        if delete_password.is_empty() {
            return Err(CbxError::Meta("empty delete password".into()));
        }
        // 与主密码相同 → 每次正常解锁都会被当成销毁，必须拒绝。
        if open_slot(
            &self.password_slot,
            &self.argon_salt,
            delete_password.as_bytes(),
            self.kdf_params(),
            AAD_PASSWORD,
        )
        .is_ok()
        {
            return Err(CbxError::Policy);
        }
        if self.is_duress(delete_password)? {
            return Err(CbxError::Policy);
        }
        let salt = random_array::<16>()?;
        let mut raw = crate::kdf::argon2id_raw(delete_password.as_bytes(), &salt, self.kdf_params())?;
        let hash = hex::encode(raw);
        wipe(&mut raw);
        self.delete = Some(DuressVerifier { argon_salt: hex::encode(salt), hash });
        Ok(())
    }

    /// v2 delete-password verifier. The "candidate must not open the password
    /// slot" check goes through the v2 slot with the real hardware secret `h`.
    pub fn set_delete_v2(&mut self, delete_password: &str, h: &[u8; 32]) -> Result<()> {
        let _ = self.require_v2_hw()?;
        if delete_password.is_empty() {
            return Err(CbxError::Meta("empty delete password".into()));
        }
        let opens_main = open_slot_v2(
            &self.password_slot,
            &self.argon_salt,
            delete_password,
            self.kdf_params(),
            h,
            &aad_password_v2(&self.vault_id),
        )
        .is_ok();
        if opens_main {
            return Err(CbxError::Policy);
        }
        if self.is_duress(delete_password)? {
            return Err(CbxError::Policy);
        }
        let salt = random_array::<16>()?;
        let mut raw = argon2id_raw(delete_password.as_bytes(), &salt, self.kdf_params())?;
        let hash = hex::encode(raw);
        wipe(&mut raw);
        self.delete = Some(DuressVerifier { argon_salt: hex::encode(salt), hash });
        Ok(())
    }

    /// 移除删除密码 verifier；不触碰任何数据/密钥/其它槽位（v1/v2 通用，无需 H）。
    pub fn clear_delete(&mut self) {
        self.delete = None;
    }

    /// Re-wraps the VMK under a new password (new salt), v1 only.
    pub fn change_password(&mut self, old_password: &str, new_password: &str) -> Result<()> {
        self.validate_v1()?;
        if new_password.is_empty() {
            return Err(CbxError::Meta("empty password".into()));
        }
        let vmk = self.unlock(old_password)?;
        // If the new main password matched the duress verifier, every future
        // unlock would enter the decoy branch. Reject before re-sealing.
        if self.is_duress(new_password)? {
            return Err(CbxError::Policy);
        }
        if self.is_delete(new_password)? {
            return Err(CbxError::Policy);
        }
        let salt = random_array::<16>()?;
        let slot = seal(&vmk, &salt, new_password.as_bytes(), self.kdf_params(), AAD_PASSWORD)?;
        self.argon_salt = hex::encode(salt);
        self.password_slot = slot;
        Ok(())
    }

    /// v2 change password: H, `hardware_slot`, `vault_id`, recovery slot and
    /// verifiers stay untouched; only `password_slot` + `argon_salt` are rebuilt.
    /// Old password may not hit delete/duress (16 / 9); a new password equal to
    /// duress/delete is rejected with `Policy` (15) before any mutation.
    pub fn change_password_v2(&mut self, old_password: &str, new_password: &str, h: &[u8; 32]) -> Result<()> {
        self.change_password_v2_inner(old_password, new_password, h, None)
    }

    /// FFI variant: additionally verifies that the VMK unwrapped from the old
    /// password is the VMK held by the active session (guards cross-vault handles).
    pub fn change_password_v2_with_session_vmk(
        &mut self,
        old_password: &str,
        new_password: &str,
        h: &[u8; 32],
        session_vmk: &Vmk,
    ) -> Result<()> {
        self.change_password_v2_inner(old_password, new_password, h, Some(session_vmk))
    }

    fn change_password_v2_inner(
        &mut self,
        old_password: &str,
        new_password: &str,
        h: &[u8; 32],
        session_vmk: Option<&Vmk>,
    ) -> Result<()> {
        let _ = self.require_v2_hw()?;
        if new_password.is_empty() {
            return Err(CbxError::Meta("empty password".into()));
        }
        if self.is_delete(old_password)? {
            return Err(CbxError::Delete);
        }
        if self.is_duress(old_password)? {
            return Err(CbxError::Duress);
        }
        let vmk = open_slot_v2(
            &self.password_slot,
            &self.argon_salt,
            old_password,
            self.kdf_params(),
            h,
            &aad_password_v2(&self.vault_id),
        )?;
        if self.is_duress(new_password)? {
            return Err(CbxError::Policy);
        }
        if self.is_delete(new_password)? {
            return Err(CbxError::Policy);
        }
        let salt = random_array::<16>()?;
        let slot = seal_v2(&vmk, &salt, new_password, self.kdf_params(), h, &aad_password_v2(&self.vault_id))?;
        if let Some(expected) = session_vmk {
            if expected.as_bytes() != vmk.as_bytes() {
                return Err(CbxError::Corrupted);
            }
        }
        self.argon_salt = hex::encode(salt);
        self.password_slot = slot;
        Ok(())
    }

    /// v1 → v2 migration (after a successful v1 password unlock). Re-wraps the
    /// SAME VMK under a new v2 password slot (new salt, same password), writes
    /// the given `hardware_slot` + new `v2-` vault id, sets `schema=2` and
    /// `fail_count=0`. Recovery slot/salt, duress, delete and `meta_tag` are
    /// preserved untouched. Every fallible step runs before mutation, so an
    /// error leaves the meta exactly as it was (no v1 backup is ever written).
    pub fn enable_hardware(
        &mut self,
        h: &[u8; 32],
        hardware_slot: HardwareSlot,
        new_vault_id: &str,
        password: &str,
    ) -> Result<()> {
        self.enable_hardware_inner(h, hardware_slot, new_vault_id, password, None)
    }

    /// FFI variant: additionally verifies that the v1 password unwraps the VMK
    /// held by the active session (guards cross-vault handles).
    pub fn enable_hardware_with_session_vmk(
        &mut self,
        h: &[u8; 32],
        hardware_slot: HardwareSlot,
        new_vault_id: &str,
        password: &str,
        session_vmk: &Vmk,
    ) -> Result<()> {
        self.enable_hardware_inner(h, hardware_slot, new_vault_id, password, Some(session_vmk))
    }

    fn enable_hardware_inner(
        &mut self,
        h: &[u8; 32],
        hardware_slot: HardwareSlot,
        new_vault_id: &str,
        password: &str,
        session_vmk: Option<&Vmk>,
    ) -> Result<()> {
        self.require_v1_for_migration()?;
        validate_v2_vault_id(new_vault_id)?;
        hardware_slot.validate()?;
        if self.is_delete(password)? {
            return Err(CbxError::Delete);
        }
        if self.is_duress(password)? {
            return Err(CbxError::Duress);
        }
        let v1_vmk = open_slot(
            &self.password_slot,
            &self.argon_salt,
            password.as_bytes(),
            self.kdf_params(),
            AAD_PASSWORD,
        )?;
        if let Some(expected) = session_vmk {
            if expected.as_bytes() != v1_vmk.as_bytes() {
                return Err(CbxError::Corrupted);
            }
        }
        let salt = random_array::<16>()?;
        let slot = seal_v2(&v1_vmk, &salt, password, self.kdf_params(), h, &aad_password_v2(new_vault_id))?;
        // Commit only after every fallible step succeeded.
        self.vault_id = new_vault_id.to_string();
        self.argon_salt = hex::encode(salt);
        self.password_slot = slot;
        self.hardware_slot = Some(hardware_slot);
        self.schema = META_SCHEMA_V2;
        self.fail_count = 0;
        Ok(())
    }

    /// Recovery reset (handle opened with the recovery key; `vmk` is the session
    /// VMK, never a password-derived one). Rebuilds the password slot and resets
    /// `fail_count`; recovery slot/salt, duress and delete are preserved.
    ///
    /// - v2 or downgrade-marked meta (`schema==2`, `hardware_slot.is_some()` or
    ///   `v2-` vault id): `hw` is mandatory (else 17), `new_vault_id` must be a
    ///   valid `v2-` id, and the new slot is H-bound with `schema=2`.
    /// - plain v1 + `hw`: upgrades to v2 with `hardware_slot` + `new_vault_id`.
    /// - plain v1 without `hw`: availability fallback, in-place v1 reset; the
    ///   vault id, `schema=1` and absence of `hardware_slot` are left as they are.
    ///
    /// A new password equal to duress/delete is rejected with `Policy` (15).
    pub fn reset_password(
        &mut self,
        hw: Option<(&[u8; 32], HardwareSlot)>,
        new_password: &str,
        new_vault_id: Option<&str>,
        vmk: &Vmk,
    ) -> Result<()> {
        if new_password.is_empty() {
            return Err(CbxError::Meta("empty password".into()));
        }
        if self.is_duress(new_password)? || self.is_delete(new_password)? {
            return Err(CbxError::Policy);
        }
        let marked =
            self.schema == META_SCHEMA_V2 || self.hardware_slot.is_some() || is_v2_vault_id(&self.vault_id);
        if hw.is_none() && new_vault_id.is_some() {
            // A v2 vault id is only meaningful together with a hardware secret;
            // the pure-v1 fallback is an in-place reset that keeps its vault id.
            return Err(if marked {
                CbxError::HardwareRequired
            } else {
                CbxError::Meta("new_vault_id requires hardware secret".into())
            });
        }
        let kdf = self.kdf_params();
        match (marked, hw) {
            (true, None) => {
                // A hardware-bound (or downgrade-marked) vault must never be
                // rewritten as a plain v1 password slot from a recovery session.
                return Err(CbxError::HardwareRequired);
            }
            (_, Some((h, slot))) => {
                let id = new_vault_id.ok_or(CbxError::HardwareRequired)?;
                validate_v2_vault_id(id)?;
                slot.validate()?;
                let salt = random_array::<16>()?;
                let sealed = seal_v2(vmk, &salt, new_password, kdf, h, &aad_password_v2(id))?;
                // Commit only after every fallible step succeeded.
                self.password_slot = sealed;
                self.argon_salt = hex::encode(salt);
                self.vault_id = id.to_string();
                self.hardware_slot = Some(slot);
                self.schema = META_SCHEMA_V2;
            }
            (false, None) => {
                let salt = random_array::<16>()?;
                let sealed = seal(vmk, &salt, new_password.as_bytes(), kdf, AAD_PASSWORD)?;
                self.password_slot = sealed;
                self.argon_salt = hex::encode(salt);
                // schema=1, vault_id, hardware_slot(None), recovery/duress/delete untouched.
            }
        }
        self.fail_count = 0;
        Ok(())
    }

    /// 导出「硬件解绑」备份变体 meta（CBBX 内嵌用）：产出**纯 v1 形态** meta，
    /// 备份文件只由主密码保护，换机 / 清数据 / Keystore 别名丢失后凭主密码直接恢复。
    ///
    /// 变换规则（`self` 永不被修改）：
    /// - 先验证 [password] 是当前主密码：带 `hardware_slot` 的 v2 槽需要真实 `H`
    ///   （[h] 为 None 时 `HardwareRequired`，密码错 / `H` 错为 `BadPassword`）；
    ///   v1 槽直接验证。解出的 VMK 必须等于会话 [vmk]（防跨库句柄，否则 `Corrupted`）。
    /// - `password_slot` 用**无 H 的 v1 KEK**（`Argon2id(password, 新盐) →
    ///   HKDF("cbx/slot-key/v1")`，AAD = `cbx/vault/password-slot`）重新封装同一 VMK，
    ///   即复用 [`open_slot`] 的派生路径，旧解锁代码可直接解开；
    /// - `argon_salt` 换新随机盐；`hardware_slot` 清空；`meta_tag` 清空（canonical
    ///   已变且跨设备无 Keystore HMAC 密钥，恢复后由本机重新补签）；
    /// - `schema` 降为 1、`vault_id` 经 [`unbound_vault_id`] 转 v1 格式（保留 hex 核心），
    ///   使解绑 meta 成为合法 v1 meta：现有 v1 解锁 / 改密 / 胁迫 / 删除路径原样可用，
    ///   恢复到设备后由既有 v1→v2 迁移（[`Self::enable_hardware`]）自动重建硬件绑定；
    /// - `kdf` / `recovery_slot` / `recovery_salt` / `duress` / `delete` / `fail_count`
    ///   原样保留（恢复槽与胁迫/删除验证器不依赖 H）。
    ///
    /// 安全取舍（用户拍板）：备份可被离线爆破（只有主密码的 Argon2id 门槛），
    /// 换取换机 / 清数据后主密码可救回数据；vault 数据 / 对象 / 索引不变，只换密钥槽。
    pub fn export_unbound(&self, vmk: &Vmk, password: &str, h: Option<&[u8; 32]>) -> Result<VaultMeta> {
        if password.is_empty() {
            return Err(CbxError::Meta("empty password".into()));
        }
        // Verify the password against the CURRENT slot first (never export a backup
        // that the same password cannot open) and bind the result to the session VMK.
        let opened = if self.hardware_slot.is_some() {
            let h = h.ok_or(CbxError::HardwareRequired)?;
            open_slot_v2(
                &self.password_slot,
                &self.argon_salt,
                password,
                self.kdf_params(),
                h,
                &aad_password_v2(&self.vault_id),
            )?
        } else {
            open_slot(
                &self.password_slot,
                &self.argon_salt,
                password.as_bytes(),
                self.kdf_params(),
                AAD_PASSWORD,
            )?
        };
        if opened.as_bytes() != vmk.as_bytes() {
            return Err(CbxError::Corrupted);
        }
        let salt = random_array::<16>()?;
        let slot = seal(vmk, &salt, password.as_bytes(), self.kdf_params(), AAD_PASSWORD)?;
        Ok(VaultMeta {
            schema: META_SCHEMA_V1,
            vault_id: unbound_vault_id(&self.vault_id),
            kdf: self.kdf.clone(),
            argon_salt: hex::encode(salt),
            hardware_slot: None,
            password_slot: slot,
            recovery_slot: self.recovery_slot.clone(),
            recovery_salt: self.recovery_salt.clone(),
            duress: self.duress.clone(),
            delete: self.delete.clone(),
            fail_count: self.fail_count,
            meta_tag: None,
        })
    }
}

/// 256-bit recovery key rendered as 8 groups of 8 uppercase hex chars.
pub fn generate_recovery_key() -> Result<String> {
    let raw = random_array::<32>()?;
    Ok(encode_recovery_key(&raw))
}

pub fn encode_recovery_key(raw: &[u8; 32]) -> String {
    let h = hex::encode_upper(raw);
    h.as_bytes()
        .chunks(8)
        .map(|c| std::str::from_utf8(c).unwrap().to_string())
        .collect::<Vec<_>>()
        .join("-")
}

/// Accepts dashes/spaces/case-insensitively.
pub fn decode_recovery_key(s: &str) -> Result<[u8; 32]> {
    let cleaned: String = s.chars().filter(|c| c.is_ascii_hexdigit()).collect();
    if cleaned.len() != 64 {
        return Err(CbxError::BadPassword);
    }
    let bytes = hex::decode(&cleaned).map_err(|_| CbxError::BadPassword)?;
    let mut out = [0u8; 32];
    out.copy_from_slice(&bytes);
    Ok(out)
}
