use std::fs::File;
use std::io::{self, Read};
use std::path::Path;

use super::Error;

#[cfg(unix)]
pub(super) struct Directory(File);
#[cfg(not(unix))]
pub(super) struct Directory(std::path::PathBuf);

#[cfg(unix)]
impl Directory {
    pub(super) fn open(path: &Path) -> io::Result<Self> {
        use rustix::fs::{Mode, OFlags, open};
        let flags = OFlags::RDONLY | OFlags::DIRECTORY | OFlags::CLOEXEC;
        Ok(Self(open(path, flags, Mode::empty())?.into()))
    }

    // Pin the run directory across both reads and never follow artifact symlinks.
    pub(super) fn run(&self, id: &str) -> io::Result<Self> {
        use rustix::fs::{Mode, OFlags, openat};
        let flags = OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC;
        Ok(Self(openat(&self.0, id, flags, Mode::empty())?.into()))
    }

    fn file(&self, name: &str) -> io::Result<File> {
        use rustix::fs::{Mode, OFlags, openat};
        // A FIFO substituted for a run file must not stall a server startup.
        let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC;
        Ok(openat(&self.0, name, flags, Mode::empty())?.into())
    }
}

#[cfg(not(unix))]
impl Directory {
    pub(super) fn open(path: &Path) -> io::Result<Self> {
        if !path.is_dir() {
            return Err(io::Error::other("expected a runs directory"));
        }
        Ok(Self(path.to_owned()))
    }

    pub(super) fn run(&self, id: &str) -> io::Result<Self> {
        let path = self.0.join(id);
        if !path.symlink_metadata()?.is_dir() {
            return Err(io::Error::other("expected a run directory"));
        }
        Ok(Self(path))
    }

    fn file(&self, name: &str) -> io::Result<File> {
        let path = self.0.join(name);
        if !path.symlink_metadata()?.is_file() {
            return Err(io::Error::other("expected a regular run file"));
        }
        File::open(path)
    }
}

impl Directory {
    pub(super) fn read(&self, name: &str, limit: usize) -> Result<Vec<u8>, Error> {
        let file = self.file(name)?;
        let meta = file.metadata()?;
        if !meta.is_file() || meta.len() > limit as u64 {
            return Err(Error::Invalid("oversized or non-regular run file"));
        }
        let mut bytes = Vec::with_capacity(meta.len() as usize + 1);
        file.take(limit as u64 + 1).read_to_end(&mut bytes)?;
        if bytes.len() > limit {
            return Err(Error::Invalid("run file exceeds size limit"));
        }
        Ok(bytes)
    }
}

pub(super) fn sync(_path: &Path) -> io::Result<()> {
    #[cfg(unix)]
    File::open(_path)?.sync_all()?;
    Ok(())
}
