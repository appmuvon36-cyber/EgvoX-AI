//! The same integers as ../signals.py, without dependencies.
use std::io::{self, BufWriter, Read, Write};

const W: usize = 320;
const H: usize = 180;
const R: i32 = 16;
const CELL: usize = 20;

/// Shift of profile `a` against `b` within R samples; the smallest one wins a tie.
fn shift(a: &[i32], b: &[i32]) -> i32 {
    let n = a.len() as i32;
    (-R..=R)
        .map(|d| {
            let cost: i64 = (R..n - R).map(|i| (a[i as usize] - b[(i - d) as usize]).abs() as i64).sum();
            (cost, d.abs(), d)
        })
        .min()
        .unwrap()
        .2
}

fn main() -> io::Result<()> {
    let mut input = io::stdin().lock();
    let mut out = BufWriter::new(io::stdout().lock());
    let (mut now, mut old) = (vec![0u8; W * H], vec![0u8; W * H]);
    let mut profiles: Option<(Vec<i32>, Vec<i32>)> = None;
    while input.read_exact(&mut now).is_ok() {
        let (mut cols, mut rows) = (vec![0i32; W], vec![0i32; H]);
        let (mut dark, mut bright) = (0u32, 0u32);
        for (y, row) in now.chunks_exact(W).enumerate() {
            for (x, &p) in row.iter().enumerate() {
                cols[x] += p as i32;
                rows[y] += p as i32;
                dark += (p <= 16) as u32;
                bright += (p >= 235) as u32;
            }
        }
        let (mut lap_sum, mut lap_squares) = (0i64, 0i64);
        for y in 1..H - 1 {
            let (up, mid, down) = (&now[(y - 1) * W..y * W], &now[y * W..(y + 1) * W], &now[(y + 1) * W..(y + 2) * W]);
            for x in 1..W - 1 {
                let v = 4 * mid[x] as i32 - up[x] as i32 - down[x] as i32 - mid[x - 1] as i32 - mid[x + 1] as i32;
                lap_sum += v as i64;
                lap_squares += (v * v) as i64;
            }
        }
        write!(out, "{},{dark},{bright},{lap_sum},{lap_squares}", rows.iter().sum::<i32>())?;
        if let Some((old_cols, old_rows)) = &profiles {
            let (dx, dy) = (shift(&cols, old_cols), shift(&rows, old_rows));
            let difference: u64 = now.iter().zip(&old).map(|(a, b)| a.abs_diff(*b) as u64).sum();
            let mut cells = [0u32; (W / CELL) * (H / CELL)];
            let (x0, x1) = (dx.max(0) as usize, (W as i32 + dx.min(0)) as usize);
            for y in dy.max(0) as usize..(H as i32 + dy.min(0)) as usize {
                let before = &old[((y as i32 - dy) as usize) * W..][..W];
                for x in x0..x1 {
                    cells[y / CELL * (W / CELL) + x / CELL] += now[y * W + x].abs_diff(before[(x as i32 - dx) as usize]) as u32;
                }
            }
            write!(out, ",{difference},{dx},{dy},{},{}", cells.iter().sum::<u32>(), cells.iter().max().unwrap())?;
        }
        writeln!(out)?;
        profiles = Some((cols, rows));
        std::mem::swap(&mut now, &mut old);
    }
    Ok(())
}
