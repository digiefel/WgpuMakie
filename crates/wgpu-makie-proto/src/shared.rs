//! The bytes of a typed array, which the viewer either owns or reads in place from the memory of
//! the Julia process that loaded it.
//!
//! When Julia loads the viewer as a library, it sends a large array as a MessagePack extension that
//! holds the address and length of the array's memory, and a *share*, a number that names the
//! array. Julia keeps the array, unchanged, until the viewer drops its last [`Bytes`] of it; the
//! viewer then gives the share to the function that [`set_release`] set, and Julia lets the array
//! go. A message from anywhere else must hold the bytes themselves: [`accept_shared`] turns on
//! the extension, and only the library calls it.

use serde::de::{self, Deserializer, SeqAccess, Visitor};
use serde::{Deserialize, Serialize, Serializer};
use std::fmt;
use std::ops::Deref;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, OnceLock};

/// The MessagePack extension type of an array that Julia shares: 24 bytes, the address, the
/// length in bytes and the share, each a little-endian `u64`.
pub const SHARED_EXT_TYPE: i8 = 42;

static ACCEPT_SHARED: AtomicBool = AtomicBool::new(false);
static RELEASE: OnceLock<fn(u64)> = OnceLock::new();

/// Read shared arrays from now on. Call it only in the process whose memory the addresses name.
pub fn accept_shared() {
    ACCEPT_SHARED.store(true, Ordering::Release);
}

/// Set the function that gets the share of each array that the viewer no longer reads.
pub fn set_release(release: fn(u64)) {
    let _ = RELEASE.set(release);
}

// An array in the memory of Julia's process, which Julia keeps until the drop.
struct SharedRegion {
    ptr: *const u8,
    len: usize,
    share: u64,
}

// SAFETY: Julia does not change or free the memory until `release` gets the share, so any thread
// may read it.
unsafe impl Send for SharedRegion {}
unsafe impl Sync for SharedRegion {}

impl Drop for SharedRegion {
    fn drop(&mut self) {
        if let Some(release) = RELEASE.get() {
            release(self.share);
        }
    }
}

/// The bytes of a typed array: owned by the viewer, or shared by Julia. A clone shares the bytes.
#[derive(Clone)]
pub enum Bytes {
    Owned(Arc<Vec<u8>>),
    Shared(Arc<SharedRegionHandle>),
}

/// An array that Julia shares, as [`Bytes::Shared`] holds it.
pub struct SharedRegionHandle(SharedRegion);

impl Bytes {
    pub fn new() -> Self {
        Bytes::Owned(Arc::new(Vec::new()))
    }

    pub fn as_slice(&self) -> &[u8] {
        match self {
            Bytes::Owned(v) => v.as_slice(),
            Bytes::Shared(s) if s.0.len == 0 => &[],
            // SAFETY: Julia keeps `len` bytes at `ptr` unchanged while the region lives.
            Bytes::Shared(s) => unsafe { std::slice::from_raw_parts(s.0.ptr, s.0.len) },
        }
    }

    /// The bytes as a vector of the viewer's own, copied unless they are owned and not shared.
    pub fn into_vec(self) -> Vec<u8> {
        match self {
            Bytes::Owned(v) => Arc::try_unwrap(v).unwrap_or_else(|v| v.as_ref().clone()),
            shared => shared.as_slice().to_vec(),
        }
    }

    /// Whether Julia shares these bytes.
    pub fn is_shared(&self) -> bool {
        matches!(self, Bytes::Shared(_))
    }
}

impl Default for Bytes {
    fn default() -> Self {
        Bytes::new()
    }
}

impl From<Vec<u8>> for Bytes {
    fn from(v: Vec<u8>) -> Self {
        Bytes::Owned(Arc::new(v))
    }
}

impl Deref for Bytes {
    type Target = [u8];
    fn deref(&self) -> &[u8] {
        self.as_slice()
    }
}

impl fmt::Debug for Bytes {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let kind = if self.is_shared() { "shared" } else { "owned" };
        write!(f, "Bytes({} bytes, {kind})", self.len())
    }
}

impl PartialEq for Bytes {
    fn eq(&self, other: &Self) -> bool {
        self.as_slice() == other.as_slice()
    }
}

impl Serialize for Bytes {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_bytes(self.as_slice())
    }
}

impl<'de> Deserialize<'de> for Bytes {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        deserializer.deserialize_any(BytesVisitor)
    }
}

struct BytesVisitor;

impl<'de> Visitor<'de> for BytesVisitor {
    type Value = Bytes;

    fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("binary data, or an array that Julia shares")
    }

    fn visit_bytes<E: de::Error>(self, v: &[u8]) -> Result<Bytes, E> {
        Ok(Bytes::from(v.to_vec()))
    }

    fn visit_byte_buf<E: de::Error>(self, v: Vec<u8>) -> Result<Bytes, E> {
        Ok(Bytes::from(v))
    }

    fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<Bytes, A::Error> {
        let mut out = Vec::new();
        while let Some(b) = seq.next_element::<u8>()? {
            out.push(b);
        }
        Ok(Bytes::from(out))
    }

    // A MessagePack extension: its type, then its data.
    fn visit_newtype_struct<D: Deserializer<'de>>(self, d: D) -> Result<Bytes, D::Error> {
        let (kind, data): (i8, serde_bytes::ByteBuf) = Deserialize::deserialize(d)?;
        if kind != SHARED_EXT_TYPE || data.len() != 24 {
            return Err(de::Error::custom("unknown MessagePack extension"));
        }
        if !ACCEPT_SHARED.load(Ordering::Acquire) {
            return Err(de::Error::custom("this viewer does not read shared arrays"));
        }
        let word = |i: usize| u64::from_le_bytes(data[i * 8..i * 8 + 8].try_into().unwrap());
        let region = SharedRegion { ptr: word(0) as usize as *const u8, len: word(1) as usize, share: word(2) };
        Ok(Bytes::Shared(Arc::new(SharedRegionHandle(region))))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::AtomicU64;

    static RELEASED: AtomicU64 = AtomicU64::new(0);

    #[test]
    fn a_shared_array_is_read_in_place_and_released_after_its_last_clone() {
        accept_shared();
        set_release(|share| RELEASED.store(share, Ordering::SeqCst));
        let values: Vec<u8> = (0..64).collect();
        let mut data = Vec::new();
        for word in [values.as_ptr() as u64, values.len() as u64, 7] {
            data.extend_from_slice(&word.to_le_bytes());
        }
        // The extension as Julia packs it: Ext8 marker, length 24, type 42, then the data.
        let mut msg = vec![0xc7, 24, SHARED_EXT_TYPE as u8];
        msg.extend_from_slice(&data);
        let bytes: Bytes = rmp_serde::from_slice(&msg).unwrap();
        assert!(bytes.is_shared());
        assert_eq!(bytes.as_ptr(), values.as_ptr());
        assert_eq!(&*bytes, values.as_slice());
        let clone = bytes.clone();
        drop(bytes);
        assert_eq!(RELEASED.load(Ordering::SeqCst), 0);
        drop(clone);
        assert_eq!(RELEASED.load(Ordering::SeqCst), 7);
    }

    #[test]
    fn plain_binary_data_is_owned() {
        let msg = rmp_serde::to_vec(&serde_bytes::ByteBuf::from(vec![1u8, 2, 3])).unwrap();
        let bytes: Bytes = rmp_serde::from_slice(&msg).unwrap();
        assert!(!bytes.is_shared());
        assert_eq!(&*bytes, &[1, 2, 3]);
    }
}
