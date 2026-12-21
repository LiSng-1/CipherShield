//! Encrypted index container: "CBXI" || nonce(12) || AES-256-GCM ct+tag
//! key = HKDF-SHA256(ikm = VMK, info = "cbx/index/v1"), AAD = "cbx/index/v1"

use crate::error::{CbxError, Result};
use crate::kdf::hkdf32;
use crate::mem::{wipe, Vmk};
use crate::util::random_array;
use aes_gcm::aead::{Aead, Payload};
use aes_gcm::{Aes256Gcm, KeyInit, Nonce};

pub const INDEX_MAGIC: &[u8; 4] = b"CBXI";
pub const INDEX_INFO: &[u8] = b"cbx/index/v1";

pub fn encrypt_index(vmk: &Vmk, plaintext: &[u8]) -> Result<Vec<u8>> {
    let mut key = hkdf32(&[], vmk.as_bytes(), INDEX_INFO);
    let cipher = Aes256Gcm::new_from_slice(&key).map_err(|_| CbxError::Corrupted)?;
    wipe(&mut key);
    let nonce = random_array::<12>()?;
    let ct = cipher
        .encrypt(Nonce::from_slice(&nonce), Payload { msg: plaintext, aad: INDEX_INFO })
        .map_err(|_| CbxError::Corrupted)?;
    let mut out = Vec::with_capacity(4 + 12 + ct.len());
    out.extend_from_slice(INDEX_MAGIC);
    out.extend_from_slice(&nonce);
    out.extend_from_slice(&ct);
    Ok(out)
}

pub fn decrypt_index(vmk: &Vmk, data: &[u8]) -> Result<Vec<u8>> {
    if data.len() < 4 + 12 + 16 {
        return Err(CbxError::Truncated);
    }
    if &data[0..4] != INDEX_MAGIC {
        return Err(CbxError::Malformed);
    }
    let mut key = hkdf32(&[], vmk.as_bytes(), INDEX_INFO);
    let cipher = Aes256Gcm::new_from_slice(&key).map_err(|_| CbxError::Corrupted)?;
    wipe(&mut key);
    cipher
        .decrypt(
            Nonce::from_slice(&data[4..16]),
            Payload { msg: &data[16..], aad: INDEX_INFO },
        )
        .map_err(|_| CbxError::Corrupted)
}
