use crate::mem::wipe;
use argon2::{Algorithm, Argon2, Params, Version};
use hkdf::Hkdf;
use sha2::Sha256;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KdfParams {
    pub m_kib: u32,
    pub t: u32,
    pub p: u32,
}

impl KdfParams {
    /// 256 MiB, t=4, p=2 (default tier, see plan §2.5)
    pub const DEFAULT: Self = Self {
        m_kib: 256 * 1024,
        t: 4,
        p: 2,
    };
    /// Low-memory tier (32 MiB)
    pub const LOW: Self = Self {
        m_kib: 32 * 1024,
        t: 3,
        p: 1,
    };
    /// Fast tier for tests only.
    pub const TEST: Self = Self {
        m_kib: 1024,
        t: 1,
        p: 1,
    };

    pub fn validate(&self) -> crate::error::Result<()> {
        if self.m_kib < 8 * self.p.max(1) || self.t == 0 || self.p == 0 {
            return Err(crate::error::CbxError::Kdf("invalid params".into()));
        }
        Ok(())
    }
}

/// Raw Argon2id output, wiped before returning.
pub fn argon2id_raw(
    secret: &[u8],
    salt: &[u8],
    params: KdfParams,
) -> crate::error::Result<[u8; 32]> {
    params.validate()?;
    let p = Params::new(params.m_kib, params.t, params.p, Some(32))
        .map_err(|e| crate::error::CbxError::Kdf(e.to_string()))?;
    let a2 = Argon2::new(Algorithm::Argon2id, Version::V0x13, p);
    let mut out = [0u8; 32];
    a2.hash_password_into(secret, salt, &mut out)
        .map_err(|e| crate::error::CbxError::Kdf(e.to_string()))?;
    Ok(out)
}

/// HKDF-SHA256 expand helper.
pub fn hkdf32(salt: &[u8], ikm: &[u8], info: &[u8]) -> [u8; 32] {
    let hk = Hkdf::<Sha256>::new(Some(salt), ikm);
    let mut okm = [0u8; 32];
    hk.expand(info, &mut okm).expect("hkdf expand 32 bytes");
    okm
}

/// HKDF-SHA256 extract step (RFC 5869): PRK = HMAC-SHA256(salt, ikm).
/// Exposed for fixed-vector tests; not part of the on-disk format.
pub fn hkdf_extract32(salt: &[u8], ikm: &[u8]) -> [u8; 32] {
    let (prk, _) = Hkdf::<Sha256>::extract(Some(salt), ikm);
    let mut out = [0u8; 32];
    out.copy_from_slice(&prk);
    out
}

/// KDF step: secret -> 32-byte slot key KEK.
pub fn derive_slot_key(secret: &[u8], salt: &[u8; 16], params: KdfParams) -> crate::error::Result<[u8; 32]> {
    let mut master = argon2id_raw(secret, salt, params)?;
    let kek = hkdf32(&[], &master, b"cbx/slot-key/v1");
    wipe(&mut master);
    Ok(kek)
}

/// v2 domain-separation constants (design §3.1). The v1 constants above are
/// frozen and shared with the recovery slot; v2 never reuses them.
pub const V2_HKDF_SALT: &[u8] = b"cbx/vault/v2";
pub const V2_SLOT_KEY_INFO: &[u8] = b"cbx/slot-key/v2";

/// v2 password-slot KEK (pure function, for fixed vectors):
/// `HKDF-SHA256(salt="cbx/vault/v2", ikm=master[32] || H[32], info="cbx/slot-key/v2")`.
///
/// `master` is the Argon2id output for the password and `h` is the 32-byte
/// hardware secret unwrapped from the Keystore-protected `hardware_slot`.
/// The concatenated IKM copy is wiped before returning; callers remain
/// responsible for wiping `master` / `h` after use.
pub fn derive_slot_key_v2(master: &[u8; 32], h: &[u8; 32]) -> [u8; 32] {
    let mut ikm = [0u8; 64];
    ikm[..32].copy_from_slice(master);
    ikm[32..].copy_from_slice(h);
    let kek = hkdf32(V2_HKDF_SALT, &ikm, V2_SLOT_KEY_INFO);
    wipe(&mut ikm);
    kek
}
