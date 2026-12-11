//! Session-owned attachments. Only metadata travels with transcripts and events.
use std::io::Cursor;
use std::path::{Path, PathBuf};

use agent_client_protocol::schema::v1::{ContentBlock, ImageContent, ResourceLink, TextContent};
use base64::{engine::general_purpose::STANDARD, Engine};
use image::ImageDecoder;
use serde::{Deserialize, Serialize};

use crate::error::{Error, Result};

pub const MAX_FILE: usize = 20 * 1024 * 1024;
pub const MAX_MESSAGE: usize = 40 * 1024 * 1024;
pub const MAX_COUNT: usize = 4;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, specta::Type)]
pub struct Attachment {
    pub id: String,
    pub name: String,
    pub mime: String,
    pub size: u32,
    pub image: bool,
}

#[derive(Deserialize, specta::Type)]
pub struct AttachmentInput {
    pub name: String,
    pub data: String,
}

pub struct AttachmentFile {
    pub info: Attachment,
    pub data: Vec<u8>,
}

impl AttachmentFile {
    pub fn new(name: &str, data: Vec<u8>) -> Result<Self> {
        if data.len() > MAX_FILE {
            return Err(Error::Other(
                "Each attachment must be 20 MiB or smaller.".into(),
            ));
        }
        // Keep a basename from either platform. Display names are never used
        // as a directory, and extensions are checked separately for agent paths.
        let name = name.rsplit(['/', '\\']).next().unwrap_or_default().trim();
        if name.is_empty() || name.chars().count() > 255 || name.chars().any(char::is_control) {
            return Err(Error::Other("Invalid attachment filename.".into()));
        }
        let image_mime = if data.starts_with(b"\x89PNG\r\n\x1a\n") {
            Some("image/png")
        } else if data.starts_with(b"\xff\xd8\xff") {
            Some("image/jpeg")
        } else if data.starts_with(b"GIF87a") || data.starts_with(b"GIF89a") {
            Some("image/gif")
        } else if data.starts_with(b"RIFF") && data.get(8..12) == Some(b"WEBP") {
            Some("image/webp")
        } else {
            None
        };
        Ok(Self {
            info: Attachment {
                id: crate::store::new_id("file"),
                name: name.into(),
                mime: image_mime.unwrap_or_else(|| document_mime(name)).into(),
                size: data.len() as u32,
                image: image_mime.is_some(),
            },
            data,
        })
    }

    pub fn download(self, thumbnail: bool) -> (Vec<u8>, String) {
        if thumbnail {
            if let Some(image) = resized(&self, 320, false) {
                return image;
            }
        }
        (self.data, self.info.mime)
    }

    pub fn decode(files: Vec<AttachmentInput>) -> Result<Vec<Self>> {
        if files.len() > MAX_COUNT
            || files.iter().map(|file| file.data.len()).sum::<usize>()
                > MAX_MESSAGE.div_ceil(3) * 4 + MAX_COUNT * 4
        {
            return Err(Error::Other(
                "Attach up to four files totaling 40 MiB.".into(),
            ));
        }
        files
            .into_iter()
            .map(|file| {
                if file.data.len() > MAX_FILE.div_ceil(3) * 4 {
                    return Err(Error::Other(
                        "Each attachment must be 20 MiB or smaller.".into(),
                    ));
                }
                let data = STANDARD
                    .decode(file.data)
                    .map_err(|_| Error::Other("Invalid attachment data.".into()))?;
                Self::new(&file.name, data)
            })
            .collect()
    }
}

fn document_mime(name: &str) -> &'static str {
    let extension = Path::new(name)
        .extension()
        .and_then(|ext| ext.to_str())
        .unwrap_or_default();
    match extension.to_ascii_lowercase().as_str() {
        "pdf" => "application/pdf",
        "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "pptx" => "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "csv" => "text/csv",
        "tsv" => "text/tab-separated-values",
        "md" => "text/markdown",
        "txt" | "log" => "text/plain",
        "json" => "application/json",
        "zip" => "application/zip",
        _ => "application/octet-stream",
    }
}

fn resized(file: &AttachmentFile, limit: u32, fit_only: bool) -> Option<(Vec<u8>, String)> {
    let format = match file.info.mime.as_str() {
        "image/png" => image::ImageFormat::Png,
        "image/jpeg" => image::ImageFormat::Jpeg,
        _ => return None,
    };
    let mut reader = image::ImageReader::with_format(Cursor::new(&file.data), format);
    let mut limits = image::Limits::default();
    limits.max_image_width = Some(12_000);
    limits.max_image_height = Some(12_000);
    limits.max_alloc = Some(96 * 1024 * 1024);
    reader.limits(limits);
    let mut decoder = reader.into_decoder().ok()?;
    let orientation = decoder.orientation().ok()?;
    let mut image = image::DynamicImage::from_decoder(decoder).ok()?;
    image.apply_orientation(orientation);
    if fit_only && image.width().max(image.height()) <= limit {
        return None;
    }
    let mut output = Cursor::new(Vec::new());
    image
        .resize(limit, limit, image::imageops::FilterType::Triangle)
        .write_to(&mut output, format)
        .ok()?;
    Some((output.into_inner(), file.info.mime.clone()))
}

pub fn check_message(files: &[AttachmentFile]) -> Result<()> {
    if files.len() > MAX_COUNT
        || files.iter().map(|file| file.data.len()).sum::<usize>() > MAX_MESSAGE
    {
        return Err(Error::Other(
            "Attach up to four files totaling 40 MiB.".into(),
        ));
    }
    Ok(())
}

/// New delivery copies roll back unless their transcript entry commits.
pub struct PreparedPrompt {
    blocks: Vec<ContentBlock>,
    created: Vec<PathBuf>,
}

impl PreparedPrompt {
    pub fn commit(mut self) -> Vec<ContentBlock> {
        self.created.clear();
        std::mem::take(&mut self.blocks)
    }
}

impl Drop for PreparedPrompt {
    fn drop(&mut self) {
        for path in &self.created {
            let _ = std::fs::remove_file(path);
        }
    }
}

pub fn prompt_blocks(
    text: &str,
    files: &[AttachmentFile],
    image_input: bool,
    directory: &Path,
) -> Result<PreparedPrompt> {
    let mut prepared = PreparedPrompt {
        blocks: Vec::new(),
        created: Vec::new(),
    };
    let prompt = &mut prepared.blocks;
    if !text.is_empty() {
        prompt.push(ContentBlock::Text(TextContent::new(text)));
    }
    for file in files {
        if file.info.image && image_input {
            let resized = resized(file, 2048, true);
            let (bytes, mime) = resized.as_ref().map_or(
                (file.data.as_slice(), file.info.mime.as_str()),
                |(data, mime)| (data.as_slice(), mime.as_str()),
            );
            prompt.push(ContentBlock::Image(ImageContent::new(
                STANDARD.encode(bytes),
                mime,
            )));
        } else {
            std::fs::create_dir_all(directory)?;
            let ext = Path::new(&file.info.name)
                .extension()
                .and_then(|ext| ext.to_str())
                .filter(|ext| {
                    !ext.is_empty()
                        && ext.len() <= 16
                        && ext.bytes().all(|b| b.is_ascii_alphanumeric())
                });
            let basename = match ext {
                Some(ext) => format!("{}.{}", file.info.id, ext),
                None => file.info.id.clone(),
            };
            let path = directory.join(basename);
            use std::io::Write;
            let mut target = match crate::platform::private_file::open(&path, true) {
                Ok(file) => {
                    prepared.created.push(path.clone());
                    file
                }
                Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {
                    crate::platform::private_file::open(&path, false)?
                }
                Err(error) => return Err(error.into()),
            };
            target.set_len(0)?;
            target.write_all(&file.data)?;
            let uri = url::Url::from_file_path(&path).map_err(|_| {
                Error::Other("Could not make the attachment available to the agent.".into())
            })?;
            prompt.push(ContentBlock::ResourceLink(
                ResourceLink::new(file.info.name.clone(), uri.to_string())
                    .mime_type(file.info.mime.clone())
                    .size(i64::from(file.info.size)),
            ));
            prompt.push(ContentBlock::Text(TextContent::new(format!(
                "Attached file {} is available at {}",
                file.info.name,
                path.display()
            ))));
        }
    }
    Ok(prepared)
}
