//! A deterministic, local two-axis view of selected indexed passages.
//! A cosine is always calculated in the original shared model space. The
//! drawing is only a projection. No raw vector leaves the Rust engine.
use crate::view::Scope;
use serde::{Deserialize, Serialize};

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Field {
    pub id: String,
    pub slot: usize,
}

#[derive(Debug, Serialize)]
pub struct Projection {
    pub ids: Vec<String>,
    pub points: Vec<[f64; 2]>,
    /// Row-major lower triangle, excluding the diagonal.
    pub cosines: Vec<f64>,
    /// Fraction of centered sum of squares on the two displayed axes.
    /// Zero means there was no measurable spread.
    pub retained: f64,
}

fn inner(x: &[f32], y: &[f32]) -> f64 {
    x.iter()
        .zip(y)
        .map(|(a, b)| f64::from(*a) * f64::from(*b))
        .sum()
}

pub(crate) fn build(scope: &Scope<'_>, fields: Vec<Field>) -> Projection {
    let mut ids = Vec::new();
    let mut columns = Vec::new();
    for field in fields {
        let Some(p) = scope.find(&field.id) else {
            continue;
        };
        let frame = scope.parts[p.block].frame;
        let range = frame.edges[p.ordinal as usize].vectors.range();
        let Some(index) = range.into_iter().nth(field.slot) else {
            continue;
        };
        let v = frame.vectors.at(index as u32);
        let norm = inner(v, v).sqrt();
        if norm.is_finite() && norm > 0.0 {
            columns.push((v, norm));
            ids.push(field.id);
        }
    }
    let n = ids.len();
    let mut gram = vec![vec![0.; n]; n];
    let mut cosines = Vec::with_capacity(n * n / 2);
    for i in 0..n {
        gram[i][i] = 1.;
        for j in 0..i {
            let dot = inner(columns[i].0, columns[j].0);
            let value = (dot / (columns[i].1 * columns[j].1)).clamp(-1., 1.);
            gram[i][j] = value;
            gram[j][i] = value;
            cosines.push(value);
        }
    }
    let (points, retained) = axes(gram);
    Projection {
        ids,
        points,
        cosines,
        retained,
    }
}

/// Double-center the Gram matrix of unit vectors. This is equivalent
/// to classical scaling on their Euclidean (chord) distances. Solve for
/// the leading components by symmetric cyclic Jacobi rotations. A bound
/// on selected rows keeps the O(n^3) calculation independent of corpus size.
fn axes(mut g: Vec<Vec<f64>>) -> (Vec<[f64; 2]>, f64) {
    let n = g.len();
    let mut points = vec![[0.; 2]; n];
    if n < 2 {
        return (points, 0.);
    }
    let mean: Vec<f64> = g.iter().map(|a| a.iter().sum::<f64>() / n as f64).collect();
    let grand = mean.iter().sum::<f64>() / n as f64;
    let mut basis = vec![vec![0.; n]; n];
    let mut trace = 0.;
    for (i, row) in g.iter_mut().enumerate() {
        basis[i][i] = 1.;
        for (j, v) in row.iter_mut().enumerate() {
            *v += grand - (mean[i] + mean[j]);
        }
        trace += row[i];
    }
    if trace < 1e-10 {
        return (points, 0.);
    }
    let floor = trace * 1e-13;
    for _ in 0..24 {
        let mut changed = false;
        for i in 0..n {
            for j in (i + 1)..n {
                let off = g[i][j];
                if off.abs() <= floor {
                    continue;
                }
                changed = true;
                let tau = (g[j][j] - g[i][i]) / (2. * off);
                let t = tau.signum() / (tau.abs() + tau.hypot(1.));
                let c = 1. / t.hypot(1.);
                let s = t * c;
                g[i][i] -= t * off;
                g[j][j] += t * off;
                g[i][j] = 0.;
                g[j][i] = 0.;
                // Keep eigenvectors as rows, so this rotation is contiguous.
                let (before, after) = basis.split_at_mut(j);
                for (x, y) in before[i].iter_mut().zip(&mut after[0]) {
                    (*x, *y) = (c * *x - s * *y, s * *x + c * *y);
                }
                for k in 0..n {
                    if k == i || k == j {
                        continue;
                    }
                    let x = g[i][k];
                    let y = g[j][k];
                    let a = c * x - s * y;
                    let b = s * x + c * y;
                    g[i][k] = a;
                    g[k][i] = a;
                    g[j][k] = b;
                    g[k][j] = b;
                }
            }
        }
        if !changed {
            break;
        }
    }
    let mut order: Vec<usize> = (0..n).collect();
    order.sort_by(|&i, &j| g[j][j].total_cmp(&g[i][i]));
    let mut coverage = 0.;
    for (axis, &k) in order.iter().take(2).enumerate() {
        let lambda = g[k][k];
        if lambda <= floor {
            continue;
        }
        coverage += lambda;
        let pivot = basis[k]
            .iter()
            .copied()
            .max_by(|a, b| a.abs().total_cmp(&b.abs()))
            .unwrap_or(1.);
        let scale = lambda.sqrt().copysign(pivot);
        for (xy, x) in points.iter_mut().zip(&basis[k]) {
            xy[axis] = scale * x;
        }
    }
    (points, (coverage / trace).clamp(0., 1.))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rank_two_chord_lengths_and_duplicates() {
        let rows: [[f64; 2]; 5] = [[0., 1.], [1., 0.], [-1., 0.], [0.6, 0.8], [1., 0.]];
        let gram: Vec<Vec<f64>> = rows
            .iter()
            .map(|a| rows.iter().map(|b| a[0] * b[0] + a[1] * b[1]).collect())
            .collect();
        let (xy, retained) = axes(gram.clone());
        assert!((retained - 1.).abs() < 1e-10);
        for i in 0..xy.len() {
            for j in 0..xy.len() {
                let squared = (xy[i][0] - xy[j][0]).powi(2) + (xy[i][1] - xy[j][1]).powi(2);
                assert!((squared - (2. - 2. * gram[i][j])).abs() < 1e-9);
            }
        }
    }
    #[test]
    fn nonplanar_points_report_lost_variance() {
        // Four equidistant points form a regular tetrahedron in their
        // centered space. Two axes capture exactly two thirds of the spread.
        let mut g = vec![vec![0.; 4]; 4];
        for (i, r) in g.iter_mut().enumerate() {
            r[i] = 1.;
        }
        let (xy, retained) = axes(g.clone());
        assert!((retained - 2. / 3.).abs() < 1e-12);
        assert_eq!((xy, retained), axes(g));
    }
    #[test]
    fn zero_variation_is_not_a_separation() {
        for count in [0, 1, 2, 160] {
            assert_eq!(
                axes(vec![vec![1.; count]; count]),
                (vec![[0.; 2]; count], 0.)
            );
        }
    }
}
