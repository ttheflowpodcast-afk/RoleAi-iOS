//! UTF-8 subtitle interchange and bounded, mono 48 kHz speech processing.
use std::{fmt::Write, slice, str};

const LIMIT: usize = 8 * 1024 * 1024;
const DAY: u64 = 86_400_000;

fn millis(time: &str) -> Option<u64> {
    let (whole, fraction) = time.trim().split_once([',', '.'])?;
    let mut fields = whole.rsplit(':');
    let s = fields.next()?.parse::<u64>().ok()?;
    let m = fields.next()?.parse::<u64>().ok()?;
    let h = fields.next().unwrap_or("0").parse::<u64>().ok()?;
    if h > 24 || m >= 60 || s >= 60 || fields.next().is_some()
        || !(1..=3).contains(&fraction.len()) || !fraction.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    Some(((h * 60 + m) * 60 + s) * 1000
        + fraction.parse::<u64>().ok()? * 10u64.pow(3 - fraction.len() as u32))
}

fn clock(ms: u64, kind: u32) -> String {
    let (h, m, s) = (ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60);
    if kind == 3 { return format!("{h}:{m:02}:{s:02}.{:02}", ms % 1000 / 10); }
    let sep = if kind == 1 { ',' } else { '.' };
    format!("{h:02}:{m:02}:{s:02}{sep}{:03}", ms % 1000)
}

fn plain(text: &str, ass: bool) -> String {
    let (open, close) = if ass { ('{', '}') } else { ('<', '>') };
    let mut rest = text;
    let mut out = String::new();
    while let Some((prefix, tail)) = rest.split_once(open) {
        out.push_str(prefix);
        if let Some((tag, suffix)) = tail.split_once(close) {
            if !ass && (tag.contains('\n') || tag.starts_with(' ')) {
                out.push(open);
                out.push_str(tag);
                out.push(close);
            }
            rest = suffix;
        } else {
            out.push(open);
            rest = tail;
            break;
        }
    }
    out.push_str(rest);
    if ass { out.replace("\\N", "\n").replace("\\n", "\n").replace("\\h", " ") }
    else { out.replace("&lt;", "<").replace("&gt;", ">").replace("&amp;", "&") }
}

// Each interchange record has four tab-separated columns. U+2028 encodes a line break.
fn captions(data: &str, kind: u32) -> Option<String> {
    let mut out = String::new();
    let input = data.trim_start_matches('\u{feff}').replace("\r\n", "\n").replace('\r', "\n");
    if kind == 2 { out.push_str("WEBVTT\n\n"); }
    if kind == 3 {
        out.push_str("[Script Info]\nScriptType: v4.00+\nPlayResX: 1920\nPlayResY: 1080\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Default,Arial,52,&H00FFFFFF,&H00FFFFFF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,0,2,40,40,50,1\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n");
    }
    let mut rows = 0;
    let mut lines = input.lines().peekable();
    while let Some(line) = lines.next() {
        if line.trim().is_empty() { continue; }
        let (start, end, name, text) = if kind == 0 {
            if let Some(event) = line.trim_start().strip_prefix("Dialogue:") {
                let f: Vec<_> = event.splitn(10, ',').collect();
                if f.len() != 10 { return None; }
                (millis(f[1])?, millis(f[2])?, f[4].trim().to_owned(), plain(f[9], true))
            } else if let Some((a, b)) = line.split_once("-->") {
                let mut body = String::new();
                while let Some(next) = lines.next_if(|l| !l.trim().is_empty()) {
                    if next.contains("-->") { return None; }
                    if !body.is_empty() { body.push('\n'); }
                    body.push_str(next);
                }
                let actor = body.strip_prefix("<v ").and_then(|s| s.split_once('>')).map_or("", |p| p.0);
                (millis(a)?, millis(b.split_whitespace().next()?)?, actor.to_owned(), plain(&body, false))
            } else { continue; }
        } else {
            let mut fields = line.splitn(4, '\t');
            (fields.next()?.parse().ok()?, fields.next()?.parse().ok()?, fields.next()?.to_owned(),
             fields.next()?.replace('\u{2028}', "\n"))
        };
        if start >= end || end > DAY || text.trim().is_empty() || text.len() > 32768
            || name.len() > 256 || rows >= 20000 { return None; }
        rows += 1;
        let speaker = name.replace(['\t', '\n', ',', '<', '>'], " ");
        match kind {
            0 => writeln!(out, "{start}\t{end}\t{speaker}\t{}", text.replace('\t', " ").replace('\n', "\u{2028}")).ok()?,
            1 | 2 => {
                if kind == 1 { writeln!(out, "{rows}").ok()?; }
                let tag = if kind == 2 && !speaker.is_empty() { format!("<v {speaker}>") } else { String::new() };
                let escaped = text.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;");
                writeln!(out, "{} --> {}\n{tag}{escaped}\n", clock(start, kind), clock(end, kind)).ok()?;
            }
            3 => writeln!(out, "Dialogue: 0,{},{},Default,{speaker},0,0,0,,{}",
                clock(start, kind), clock(end.max(start / 10 * 10 + 10), kind),
                text.replace(['{','}'], "").replace('\n', "\\N")).ok()?,
            _ => return None,
        }
        if out.len() > LIMIT * 2 { return None; }
    }
    (rows > 0).then_some(out)
}

/// # Safety
/// Caller owns disjoint input and output buffers for the duration of this call.
/// A null output queries the required byte count. Invalid data returns -1.
#[no_mangle]
pub unsafe extern "C" fn resona_captions(data: *const u8, count: usize, format: u32,
                                         output: *mut u8, capacity: usize) -> isize {
    if data.is_null() || count == 0 || count > LIMIT { return -1; }
    let Some(result) = str::from_utf8(slice::from_raw_parts(data, count)).ok()
        .and_then(|text| captions(text, format)) else { return -1; };
    if !output.is_null() {
        if capacity < result.len() { return -1; }
        std::ptr::copy_nonoverlapping(result.as_ptr(), output, result.len());
    }
    result.len() as isize
}

// WSOLA with a 20 ms overlap, normalized correlation and a bounded ±6 ms search.
// Follow the absolute analysis clock so alignment corrections cannot accumulate.
fn compress(input: &[f32], out: &mut [f32]) {
    const HOP: usize = 960;
    out[..HOP].copy_from_slice(&input[..HOP]);
    let mut previous = 0;
    for dst in (HOP..out.len()).step_by(HOP) {
        let len = HOP.min(out.len() - dst);
        let predicted = dst * (input.len() - len) / (out.len() - len);
        let last = previous + HOP;
        let span = len.min(input.len() - last);
        let mut best = predicted;
        let mut score = f32::NEG_INFINITY;
        let high = (predicted + 288).min(input.len() - len);
        for pos in predicted.saturating_sub(288)..=high {
            let (mut dot, mut energy) = (0.0, 1e-10_f32);
            for k in (0..span).step_by(8) {
                let x = input[pos + k];
                dot += x * input[last + k];
                energy += x * x;
            }
            let value = dot / energy.sqrt() - predicted.abs_diff(pos) as f32 * 1e-7;
            if value > score { score = value; best = pos; }
        }
        for k in 0..len {
            let x = input[best + k];
            let mix = k as f32 / span.max(1) as f32;
            out[dst + k] = if k < span { input[last + k] * (1.0 - mix) + x * mix } else { x };
        }
        previous = best;
    }
}

// BS.1770 K weighting at 48 kHz, mono dialogue. Gate 400 ms blocks every 100 ms.
fn normalize(samples: &mut [f32]) {
    let mut states = [[0.0_f64; 2]; 2];
    let mut buckets = Vec::new();
    let mut peak = 0.0_f32;
    for chunk in samples.chunks(4800) {
        let mut sum = 0.0;
        for &x in chunk.iter() {
            peak = peak.max(x.abs());
            let mut y = x as f64;
            for (z, [b0,b1,b2,a1,a2]) in states.iter_mut().zip([
                [1.53512485958697,-2.69169618940638,1.19839281085285,-1.69065929318241,0.73248077421585],
                [1.0,-2.0,1.0,-1.99004745483398,0.99007225036621]]) {
                let v = b0 * y + z[0];
                z[0] = b1 * y - a1 * v + z[1];
                z[1] = b2 * y - a2 * v;
                y = v;
            }
            sum += y * y;
        }
        buckets.push(sum / 4800.0);
    }
    buckets.resize(buckets.len().max(4), 0.0);
    let gate = |floor: f64| {
        let mut sum = 0.0;
        let mut count = 0;
        for block in buckets.windows(4) {
            let power = block.iter().sum::<f64>() / 4.0;
            if power >= floor { sum += power; count += 1; }
        }
        sum / count.max(1) as f64
    };
    let absolute = 10_f64.powf((-70.0 + 0.691) / 10.0);
    let energy = gate(absolute.max(gate(absolute) * 0.1));
    if energy <= 0.0 || peak <= 0.0 { return; }
    let gain = ((10_f64.powf((-18.0 + 0.691) / 10.0) / energy).sqrt() as f32).min(0.84 / peak).min(6.0);
    let len = samples.len();
    for (i, x) in samples.iter_mut().enumerate() {
        *x *= gain * i.min(len - 1 - i).min(144) as f32 / 144.0;
    }
}

/// # Safety
/// Both buffers must be disjoint and valid for the stated numbers of Float samples.
#[no_mangle]
pub unsafe extern "C" fn resona_dialogue(input: *const f32, count: usize, output: *mut f32, frames: usize) -> i32 {
    if input.is_null() || output.is_null() || frames == 0 || frames > count ||
        count > 48_000 * 60 || (frames < count && (frames < 2880 || count * 10 > frames * 16)) { return 0; }
    let src = slice::from_raw_parts(input, count);
    let dst = slice::from_raw_parts_mut(output, frames);
    if !src.iter().all(|x| x.is_finite()) { return 0; }
    if frames == count { dst.copy_from_slice(src); } else { compress(src, dst); }
    normalize(dst);
    1
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn round_trip() {
        let input = "\u{feff}1\r\n00:01:02,340 --> 00:01:06,790\r\nمرحبا, world\r\nnext line\r\n";
        let rows = captions(input, 0).expect("SRT");
        assert_eq!(rows, "62340\t66790\t\tمرحبا, world\u{2028}next line\n");
        for kind in 1..=3 { assert_eq!(captions(&captions(&rows, kind).expect("write"), 0), Some(rows.clone())); }
        assert_eq!(captions("WEBVTT\n\n00:01.100 --> 00:02.100 align:start\n<v A>OK",0).as_deref(),Some("1100\t2100\tA\tOK\n"));
        assert!(captions("00:06.00 --> 00:02.00\ninvalid",0).is_none());
        assert!(captions("00:01.00 --> 00:61.00\ninvalid",0).is_none());
    }
    #[test]
    fn captions_reject_invalid_buffers_and_times() {
        let input = "00:00.000 --> 00:01.050\nسلام".as_bytes();
        let mut short = [0x5au8; 3];
        unsafe {
            assert!(resona_captions(input.as_ptr(), input.len(), 0, std::ptr::null_mut(), 0) > 3);
            assert_eq!(resona_captions(input.as_ptr(), input.len(), 0, short.as_mut_ptr(), short.len()), -1);
            assert_eq!(short, [0x5a; 3]);
            assert_eq!(resona_captions([0xff].as_ptr(), 1, 0, std::ptr::null_mut(), 0), -1);
            assert_eq!(resona_captions(std::ptr::null(), 0, 0, std::ptr::null_mut(), 0), -1);
        }
        for bad in [
            "00:00.000 --> 24:00:00.001\nx", "00:00.000 --> 00:00.000\nx",
            "00:00.000 --> 00:00.0020\nx", "Dialogue: 0,0:00:01.00",
        ] {
            assert!(captions(bad, 0).is_none());
        }
    }

    #[test]
    fn dialogue_rejects_nonfinite_and_handles_short_tails() {
        for value in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
            let mut dst = [3.0f32; 1];
            assert_eq!(unsafe { resona_dialogue([value].as_ptr(), 1, dst.as_mut_ptr(), 1) }, 0);
            assert_eq!(dst[0], 3.0);
        }
        for frames in [2880, 2881, 3839, 3840, 3841, 4799] {
            for count in [frames + 1, frames * 16 / 10] {
                let src = vec![0.0f32; count];
                let mut dst = vec![1.0f32; frames + 1];
                assert_eq!(unsafe { resona_dialogue(src.as_ptr(), count, dst.as_mut_ptr(), frames) }, 1);
                assert!(dst[..frames].iter().all(|x| *x == 0.0));
                assert_eq!(dst[frames], 1.0);
            }
        }
    }

    #[test]
    fn time_and_pitch() {
        let src: Vec<_> = (0..48000).map(|i| (i as f32 * 440.0 * std::f32::consts::TAU / 48000.0).sin()).collect();
        let mut dst = vec![0.0; 36000];
        assert_eq!(unsafe { resona_dialogue(src.as_ptr(), src.len(), dst.as_mut_ptr(), dst.len()) },1);
        let cycles = dst.windows(2).filter(|w| w[0] <= 0.0 && w[1] > 0.0).count();
        assert!(cycles.abs_diff(330) < 4);
        assert!(dst.iter().all(|x| x.is_finite() && x.abs() <= 0.841));
        assert_eq!(unsafe { resona_dialogue(src.as_ptr(), src.len(), dst.as_mut_ptr(), 5000) },0);
    }
}
