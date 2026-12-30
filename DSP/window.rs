//! Streaming reference scoring for 16 kHz mono audio.
mod dub;
fn costs(input: &[f32], result: &mut [f32]) {
    for (chunk, out) in input.chunks_exact(320).zip(result) {
        let mut bad = 0u32;
        let mut active = 0u32;
        let mut silence = 0u32;
        let mut longest = 0u32;
        for &sample in chunk {
            if sample.abs() < 0.000001 {
                silence += 1;
                longest = longest.max(silence);
            } else {
                silence = 0;
            }
            if sample.abs() > 0.03 { active += 1; }
            if sample.abs() > 0.995 { bad += 1; }
        }
        // Ignore clean silence. Penalize a hard digital dropout inside speech.
        *out = if active >= 24 && longest >= 80 { 0.8 } else { 0.0 }
            + if bad >= 3 { 1.0 } else { 0.0 };
    }
}

/// # Safety
/// The caller supplies disjoint slices of count samples and count/320 costs.
#[no_mangle]
pub unsafe extern "C" fn resona_damage(src: *const f32, count: usize, dst: *mut f32) {
    if count < 320 || src.is_null() || dst.is_null() { return; }
    costs(std::slice::from_raw_parts(src, count), std::slice::from_raw_parts_mut(dst, count / 320));
}
#[test]
fn detects_damage_without_penalizing_pauses() {
    let mut x = [0.0; 1280];
    x[320..800].fill(0.2);
    x[960..].fill(1.0);
    let mut y = [0.0; 4];
    costs(&x, &mut y);
    assert_eq!(y, [0.0, 0.0, 0.8, 1.0]);
}
