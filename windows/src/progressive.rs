//! One bounded download shared by the playback decoder and the vocal worker.
//! Only decoder threads wait for bytes. The audio callback reads its normal PCM queue.
use std::io::{self, Read, Seek, SeekFrom};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;

use symphonia::core::io::MediaSource;

#[derive(Default)]
struct State {
    bytes: Vec<u8>,
    done: bool,
    failed: bool,
}

struct Buffer {
    state: Mutex<State>,
    available: Condvar,
    length: Option<u64>,
}

#[derive(Clone)]
pub struct Reader {
    buffer: Arc<Buffer>,
    position: u64,
}

impl Reader {
    pub fn start(mut response: reqwest::Response, prefix: Vec<u8>, length: Option<u64>, limit: usize) -> Self {
        let reader = Self::new(prefix, length);
        let weak = Arc::downgrade(&reader.buffer);
        tokio::spawn(async move {
            loop {
                let chunk = tokio::time::timeout(Duration::from_secs(15), response.chunk()).await;
                let Some(buffer) = weak.upgrade() else { break };
                let mut state = buffer.state.lock().unwrap();
                if state.done { break; }
                match chunk {
                    Ok(Ok(Some(bytes))) if bytes.len() <= limit - state.bytes.len() => {
                        state.bytes.extend_from_slice(&bytes);
                    }
                    Ok(Ok(None)) => {
                        state.failed = buffer.length.is_some_and(|n| n != state.bytes.len() as u64);
                        state.done = true;
                    }
                    _ => {
                        state.failed = true;
                        state.done = true;
                    }
                }
                buffer.available.notify_all();
                if state.done { break; }
            }
        });
        reader
    }

    fn new(bytes: Vec<u8>, length: Option<u64>) -> Self {
        let buffer = Buffer {
            state: Mutex::new(State { bytes, ..State::default() }),
            available: Condvar::new(),
            length,
        };
        Self { buffer: Arc::new(buffer), position: 0 }
    }

    pub fn cancel(&self) {
        let mut state = self.buffer.state.lock().unwrap();
        state.done = true;
        self.buffer.available.notify_all();
    }

    pub fn failed(&self) -> bool {
        self.buffer.state.lock().unwrap().failed
    }
}

impl Read for Reader {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        if out.is_empty() { return Ok(0); }
        let mut state = self.buffer.state.lock().unwrap();
        while self.position >= state.bytes.len() as u64 && !state.done {
            state = self.buffer.available.wait(state).unwrap();
        }
        let start = self.position as usize;
        if start >= state.bytes.len() {
            return if state.failed { Err(io::Error::other("Загрузка прервана")) } else { Ok(0) };
        }
        let n = out.len().min(state.bytes.len() - start);
        out[..n].copy_from_slice(&state.bytes[start..start+n]);
        self.position += n as u64;
        Ok(n)
    }
}

impl Seek for Reader {
    fn seek(&mut self, from: SeekFrom) -> io::Result<u64> {
        let next = match from {
            SeekFrom::Start(n) => Some(n),
            SeekFrom::Current(n) => self.position.checked_add_signed(n),
            SeekFrom::End(n) => self.byte_len().and_then(|len| len.checked_add_signed(n)),
        };
        self.position = next.filter(|&n| self.buffer.length.is_none_or(|len| n <= len))
            .ok_or(io::ErrorKind::InvalidInput)?;
        Ok(self.position)
    }
}

impl MediaSource for Reader {
    fn is_seekable(&self) -> bool { true }
    fn byte_len(&self) -> Option<u64> { self.buffer.length }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn readers_share_audio_but_not_positions() {
        let mut player = Reader::new(vec![1, 2, 3], Some(5));
        let mut vocals = player.clone();
        let mut out = [0; 5];
        assert_eq!(player.read(&mut out).unwrap(), 3);
        assert_eq!(vocals.seek(SeekFrom::End(-4)).unwrap(), 1);
        assert_eq!(vocals.read(&mut out).unwrap(), 2);
        assert_eq!(&out[..2], &[2, 3]);
        let wait = std::thread::spawn(move || player.read(&mut out).unwrap());
        vocals.cancel();
        assert_eq!(wait.join().unwrap(), 0);
    }
}
