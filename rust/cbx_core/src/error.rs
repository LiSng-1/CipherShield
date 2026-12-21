#[derive(Debug, thiserror::Error)]
pub enum CbxError {
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),
    #[error("random source unavailable")]
    Rng,
    #[error("kdf error: {0}")]
    Kdf(String),
    #[error("object malformed")]
    Malformed,
    #[error("object truncated")]
    Truncated,
    #[error("object corrupted")]
    Corrupted,
    #[error("object manifest mismatch")]
    ManifestMismatch,
    #[error("bad password")]
    BadPassword,
    #[error("duress password")]
    Duress,
    #[error("delete password")]
    Delete,
    #[error("vault meta invalid: {0}")]
    Meta(String),
    #[error("backup truncated")]
    BackupTruncated,
    #[error("backup malformed: {0}")]
    BackupMalformed(String),
    #[error("session invalid")]
    BadSession,
    #[error("json error: {0}")]
    Json(#[from] serde_json::Error),
    /// Password policy conflict that would make the password slots ambiguous
    /// (for example using the main password as the duress password).
    #[error("security policy violation")]
    Policy,
    /// A hardware-bound (schema 2) vault was handed to a v1-only operation, or
    /// a v2 operation was called without a usable 32-byte hardware secret.
    #[error("hardware-bound vault requires a v2 operation with hardware secret")]
    HardwareRequired,
}

pub type Result<T> = std::result::Result<T, CbxError>;

impl CbxError {
    /// Stable code shared with the Dart FFI layer.
    pub fn code(&self) -> i32 {
        match self {
            CbxError::Io(_) => 1,
            CbxError::Rng => 2,
            CbxError::Kdf(_) => 3,
            CbxError::Malformed => 4,
            CbxError::Truncated => 5,
            CbxError::Corrupted => 6,
            CbxError::ManifestMismatch => 7,
            CbxError::BadPassword => 8,
            CbxError::Duress => 9,
            CbxError::Meta(_) => 10,
            CbxError::BackupTruncated => 11,
            CbxError::BackupMalformed(_) => 12,
            CbxError::BadSession => 13,
            CbxError::Json(_) => 14,
            CbxError::Policy => 15,
            CbxError::Delete => 16,
            CbxError::HardwareRequired => 17,
        }
    }
}
