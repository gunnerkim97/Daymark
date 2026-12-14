//! Cosine inverted files with uncompressed float32 values (IVF-Flat).
//!
//! Each project trains its own balanced partition, even inside a mixed
//! transaction. Centroids come solely from real input vectors. Small groups
//! are exact. For larger groups, probe likely cells then rerank their members
//! by their original normalized dot products.
use crate::{Result, VECTOR};
use bytemuck::{Pod, Zeroable};

pub(crate) const EXACT: usize = 512;
const CELL_SIZE: usize = 96;
const MAX_DEPTH: u8 = 11;

pub(crate) fn normalize(v: &mut [f32]) -> Result<()> {
    if v.is_empty() || v.len() > 4096 {
        return Err(VECTOR);
    }
    // Accumulate in double precision to handle very large and subnormal input.
    let sq = v.iter().map(|&x| f64::from(x).powi(2)).sum::<f64>();
    if !sq.is_finite() || sq <= 0.0 {
        return Err(VECTOR);
    }
    let inverse = 1.0 / sq.sqrt();
    for x in v {
        *x = (f64::from(*x) * inverse) as f32;
    }
    Ok(())
}

#[inline]
pub(crate) fn cosine(a: &[f32], b: &[f32]) -> f32 {
    debug_assert_eq!(a.len(), b.len());
    // Independent partial sums let LLVM use SIMD across dimensions without
    // unsafe architecture-specific intrinsics or globally relaxed arithmetic.
    let mut sums = [0.0f32; 8];
    let (left, l_tail) = a.as_chunks::<8>();
    let (right, r_tail) = b.as_chunks::<8>();
    for (x, y) in left.iter().zip(right) {
        for j in 0..8 {
            sums[j] += x[j] * y[j];
        }
    }
    let tail = l_tail.iter().zip(r_tail).map(|(x, y)| x * y).sum::<f32>();
    (sums.iter().sum::<f32>() + tail).clamp(-1.0, 1.0)
}

#[derive(Debug, Clone, Copy, Default, Pod, Zeroable)]
#[repr(C)]
pub(crate) struct Cell {
    pub begin: u32,
    pub count: u32,
}

impl Cell {
    pub(crate) fn range(self) -> std::ops::Range<usize> {
        self.begin as usize..self.begin as usize + self.count as usize
    }
}

#[derive(Default)]
pub(crate) struct Builder {
    pub cells: Vec<Cell>,
    pub members: Vec<u32>,
    pub centers: Vec<f32>,
}

#[derive(Clone, Copy)]
pub(crate) struct Matrix<'a> {
    pub values: &'a [f32],
    pub width: usize,
}

impl<'a> Matrix<'a> {
    #[inline]
    pub fn at(self, i: u32) -> &'a [f32] {
        let start = i as usize * self.width;
        &self.values[start..start + self.width]
    }
}

impl Builder {
    /// Partition a single project's real vector IDs. The returned cell
    /// range is stored in that project's on-disk directory entry.
    pub fn add(&mut self, vectors: Matrix<'_>, ids: &[u32]) -> Cell {
        let first = self.cells.len() as u32;
        if !ids.is_empty() {
            let mut scores: Vec<(f32, u32)> = ids.iter().map(|&id| (0., id)).collect();
            self.split(vectors, &mut scores, 0);
        }
        Cell {
            begin: first,
            count: self.cells.len() as u32 - first,
        }
    }

    fn split(&mut self, vectors: Matrix<'_>, block: &mut [(f32, u32)], depth: u8) {
        let n = block.len();
        let d = vectors.width;
        if n <= CELL_SIZE || (depth == 0 && n <= EXACT) || depth >= MAX_DEPTH {
            self.cells.push(Cell {
                begin: self.members.len() as u32,
                count: n as u32,
            });
            let center = self.centers.len();
            self.centers.resize(center + d, 0.0);
            let mean = &mut self.centers[center..];
            for &(_, index) in block.iter() {
                self.members.push(index);
                for (m, x) in mean.iter_mut().zip(vectors.at(index)) {
                    *m += x;
                }
            }
            // Opposite directions can cancel in a cell.
            if normalize(mean).is_err() {
                mean.copy_from_slice(vectors.at(block[0].1));
            }
            return;
        }

        // Select two separated observations from a bounded subsample. Split
        // at the median projection onto their difference. Tie breaking by
        // ordinal keeps recursion balanced even with duplicate embeddings.
        let distant = |anchor: u32| -> u32 {
            let x = vectors.at(anchor);
            block
                .iter()
                .step_by(n.div_ceil(128))
                .map(|&(_, id)| (cosine(x, vectors.at(id)), id))
                .min_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)))
                .unwrap()
                .1
        };
        let a = distant(block[n / 2].1);
        let b = distant(a);
        let mut axis: Vec<f32> = vectors
            .at(a)
            .iter()
            .zip(vectors.at(b))
            .map(|(x, y)| x - y)
            .collect();
        let _ = normalize(&mut axis); // an all-zero axis gives equal projections
        for (score, id) in block.iter_mut() {
            *score = cosine(&axis, vectors.at(*id));
        }
        block.select_nth_unstable_by(n / 2, |a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
        let (small, large) = block.split_at_mut(n / 2);
        self.split(vectors, small, depth + 1);
        self.split(vectors, large, depth + 1);
    }
}

/// Higher probe counts improve recall at the cost of exact dot products.
/// A relationship may own up to five nearby vectors, so request enough
/// observations to supply the desired number of distinct relationships.
pub(crate) fn candidates(
    partition: Cell,
    centers: Matrix<'_>,
    query: &[f32],
    wanted: usize,
    exact: bool,
) -> Vec<u32> {
    let n = partition.count as usize;
    let probes = 4
        .max(((n as f64).sqrt() * 2.5).ceil() as usize)
        .max((wanted * 5).div_ceil(CELL_SIZE / 2) + 1)
        .min(n);
    if exact || probes >= n {
        return partition.range().map(|id| id as u32).collect();
    }
    let mut ranked: Vec<_> = partition
        .range()
        .map(|id| (cosine(query, centers.at(id as u32)), id as u32))
        .collect();
    ranked.select_nth_unstable_by(probes, |a, b| b.0.total_cmp(&a.0).then(a.1.cmp(&b.1)));
    ranked.truncate(probes);
    ranked.into_iter().map(|(_, id)| id).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn directions_require_finite_nonzero_values() {
        for mut v in [
            vec![0., 0.],
            vec![],
            vec![f32::NAN],
            vec![f32::INFINITY],
            vec![1.; 4097],
        ] {
            assert!(normalize(&mut v).is_err());
        }
        let mut v = vec![f32::MAX, f32::MAX];
        normalize(&mut v).unwrap();
        assert!((cosine(&v, &v) - 1.).abs() < 1e-6);
        assert!(cosine(&v, &[1., -1.]).abs() < 1e-6);
    }

    #[test]
    fn balanced_splits_keep_duplicates_and_disjoint_projects() {
        let values = vec![1.; 5000];
        let mat = Matrix {
            values: &values,
            width: 1,
        };
        let mut index = Builder::default();
        let first = index.add(mat, &(0..4000).collect::<Vec<_>>());
        let last = index.add(mat, &(4000..5000).collect::<Vec<_>>());
        assert_eq!(first.begin + first.count, last.begin);
        assert_eq!(index.members.len(), 5000);
        for cell in first.range() {
            assert!(
                index.members[index.cells[cell].range()]
                    .iter()
                    .all(|&v| v < 4000)
            );
        }
        assert!(
            index
                .cells
                .iter()
                .all(|cell| cell.count <= CELL_SIZE as u32)
        );
        let mut observed = index.members.clone();
        observed.sort_unstable();
        assert_eq!(observed, (0..5000).collect::<Vec<_>>());
    }
}
