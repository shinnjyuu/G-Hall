use std::{collections::BTreeMap, fmt};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Span {
    /// Half-open UTF-8 byte range. Lines and Unicode scalar columns start at 1.
    pub start_byte: usize,
    pub end_byte: usize,
    pub line: usize,
    pub column: usize,
}

#[derive(Debug)]
pub struct Diagnostic {
    pub code: &'static str,
    pub span: Span,
    pub message: String,
}
impl fmt::Display for Diagnostic {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            f,
            "{}:{} [{}] {}",
            self.span.line, self.span.column, self.code, self.message
        )
    }
}
impl std::error::Error for Diagnostic {}
pub type Result<T> = std::result::Result<T, Diagnostic>;

#[derive(Clone, Copy, Debug)]
pub struct Tok<'a> {
    pub text: &'a str,
    pub span: Span,
}
impl<'a> Tok<'a> {
    pub fn part(self, start: usize, end: usize) -> Self {
        let mut span = self.span;
        span.column += self.text[..start].chars().count();
        span.end_byte = span.start_byte + end;
        span.start_byte += start;
        Self {
            text: &self.text[start..end],
            span,
        }
    }
    pub fn split(self, c: char) -> Vec<Self> {
        let mut start = 0;
        self.text
            .split(c)
            .map(|s| {
                let token = self.part(start, start + s.len());
                start += s.len() + c.len_utf8();
                token
            })
            .collect()
    }
    pub fn error(self, code: &'static str, msg: impl Into<String>) -> Diagnostic {
        Diagnostic {
            code,
            span: self.span,
            message: msg.into(),
        }
    }
    pub fn id(self) -> Result<&'a str> {
        if self.text.len() > 32
            || !self.text.starts_with(|c: char| c.is_ascii_lowercase())
            || !self
                .text
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
        {
            return Err(self.error("E_FIELD", "标识符须匹配 [a-z][a-z0-9_]{0,31}"));
        }
        Ok(self.text)
    }
    pub fn uint(self, min: u32, max: u32) -> Result<u32> {
        self.text
            .parse::<u32>()
            .ok()
            .filter(|v| (min..=max).contains(v) && self.text.bytes().all(|b| b.is_ascii_digit()))
            .ok_or_else(|| self.error("E_RANGE", format!("需要 {min} 至 {max} 的整数")))
    }
    pub fn number(self, min: f64, max: f64) -> Result<f64> {
        self.text
            .parse::<f64>()
            .ok()
            .filter(|x| {
                (min..=max).contains(x)
                    && x.is_finite()
                    && self
                        .text
                        .bytes()
                        .all(|b| b.is_ascii_digit() || b == b'-' || b == b'.')
            })
            .ok_or_else(|| self.error("E_RANGE", format!("需要 {min} 至 {max} 的十进制数")))
    }
    pub fn triple(self, min: f64, max: f64) -> Result<[f64; 3]> {
        let parts = self.split(',');
        let [a, b, c] = parts.as_slice() else {
            return Err(self.error("E_RANGE", "需要三个以逗号分隔的数值"));
        };
        Ok([
            a.number(min, max)?,
            b.number(min, max)?,
            c.number(min, max)?,
        ])
    }
}

pub fn scan(source: &str) -> Vec<Vec<Tok<'_>>> {
    let mut lines = Vec::new();
    let mut offset = 0;
    for (n, line) in source.split_inclusive('\n').enumerate() {
        let skip = if n == 0 && line.starts_with('\u{feff}') {
            3
        } else {
            0
        };
        let mut start = None;
        let mut words = Vec::new();
        let line = &line[skip..];
        // Track scalar columns independently from UTF-8 byte offsets.
        for (col, (i, ch)) in line.char_indices().chain([(line.len(), ' ')]).enumerate() {
            if ch.is_ascii_whitespace() {
                if let Some((s, c)) = start.take() {
                    words.push(Tok {
                        text: &line[s..i],
                        span: Span {
                            line: n + 1,
                            column: c,
                            start_byte: offset + skip + s,
                            end_byte: offset + skip + i,
                        },
                    });
                }
            } else if start.is_none() {
                if line[i..].starts_with("//") {
                    break;
                }
                start = Some((i, col + 1));
            }
        }
        if !words.is_empty() {
            lines.push(words);
        }
        offset += skip + line.len();
    }
    lines
}

pub struct Row<'a> {
    pub kind: &'a str,
    pub id: Tok<'a>,
    pub attrs: BTreeMap<&'a str, Tok<'a>>,
    pub music: Vec<Tok<'a>>,
}
impl<'a> Row<'a> {
    pub fn get(&self, key: &str) -> Result<Tok<'a>> {
        self.attrs
            .get(key)
            .copied()
            .ok_or_else(|| self.id.error("E_FIELD", format!("缺少字段 {key}")))
    }
}
pub struct Document<'a>(pub Vec<Row<'a>>);
impl<'a> Document<'a> {
    pub fn rows(&self, kind: &'static str) -> impl Iterator<Item = &Row<'a>> {
        self.0.iter().filter(move |r| r.kind == kind)
    }
    pub fn one(&self, kind: &'static str) -> Result<&Row<'a>> {
        self.rows(kind)
            .next()
            .ok_or_else(|| self.0[0].id.error("E_FIELD", format!("缺少声明 {kind}")))
    }
}

pub fn parse(lines: Vec<Vec<Tok<'_>>>) -> Result<Document<'_>> {
    let first = lines.first().map(|l| l[0]).unwrap_or(Tok {
        text: "",
        span: Span {
            start_byte: 0,
            end_byte: 0,
            line: 1,
            column: 1,
        },
    });
    if lines
        .first()
        .is_none_or(|l| l.len() != 2 || l[0].text != "ghall" || l[1].text != "1")
    {
        let at = lines
            .first()
            .and_then(|l| l.get(1))
            .copied()
            .filter(|_| first.text == "ghall")
            .unwrap_or(first);
        return Err(at.error("E_VERSION", "首个声明必须是 ghall 1"));
    }
    let mut rows = vec![Row {
        kind: "ghall",
        id: first,
        attrs: BTreeMap::new(),
        music: vec![],
    }];
    let mut ids = BTreeMap::new();
    let mut singles = BTreeMap::new();
    for line in lines.into_iter().skip(1) {
        let tag = line[0];
        let kind = tag.text;
        let fields = match kind {
            "audio" => "rate seed tail_ms",
            "score" => "bpm meter bars",
            "performance" => "mode seed style",
            "player" => "inst visual",
            "conductor" => "pos rot visual",
            "mat" => "abs scatter",
            "room" => "size wall floor ceiling left right front back visual",
            "inst" => {
                "model pos rot pick mallet rim inharm ombak_hz pressure bow breath jet decay_s damp gain_db visual"
            }
            "mic" => "model pos rot visual",
            "voice" => "inst vel",
            "key" => "at pos rot",
            "batch" => "rooms mics",
            "bar" => "",
            "ghall" => return Err(tag.error("E_VERSION", "版本声明只能出现一次")),
            _ => return Err(tag.error("E_KIND", format!("未知声明 {kind}"))),
        };
        let single = matches!(kind, "audio" | "score" | "batch" | "performance");
        let id = if single {
            if singles.insert(kind, tag.span.line).is_some() {
                return Err(tag.error("E_DUP", "重复的全局声明"));
            }
            tag
        } else {
            let id = *line.get(1).ok_or_else(|| tag.error("E_FIELD", "缺少 ID"))?;
            id.id()?;
            if !matches!(kind, "bar" | "key")
                && let Some(prev) = ids.insert(id.text, id.span.line)
            {
                return Err(id.error("E_DUP_ID", format!("ID 已在第 {prev} 行声明")));
            }
            id
        };
        let mut row = Row {
            kind,
            id,
            attrs: BTreeMap::new(),
            music: vec![],
        };
        if kind == "bar" {
            if line.len() < 6 || line[3].text != "|" || line.last().unwrap().text != "|" {
                return Err(id.error("E_NOTE", "应为 bar 声部 编号 | 音符 ... |"));
            }
            row.music.push(line[2]);
            row.music.extend_from_slice(&line[4..line.len() - 1]);
        } else {
            for &tok in &line[if single { 1 } else { 2 }..] {
                let Some(pos) = tok.text.find('=') else {
                    return Err(tok.error("E_FIELD", "需要 字段=值"));
                };
                let key = tok.part(0, pos);
                let val = tok.part(pos + 1, tok.text.len());
                if !fields.split_ascii_whitespace().any(|f| f == key.text) {
                    return Err(key.error("E_FIELD", format!("未知字段 {}", key.text)));
                }
                if val.text.is_empty() {
                    return Err(val.error("E_FIELD", "缺少字段值"));
                }
                if row.attrs.insert(key.text, val).is_some() {
                    return Err(key.error("E_DUP", "字段重复"));
                }
            }
        }
        rows.push(row);
    }
    Ok(Document(rows))
}
