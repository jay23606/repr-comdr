//! Resistive network of the board: nets are nodes, parts are resistances
//! between them. First piece of the component-level circuit model (roadmap
//! step 2, see docs/architecture.md): it answers what an ohmmeter shows
//! between two nets of an unpowered board.
//!
//! The solver is plain nodal analysis: inject 1 A into one node, hold the
//! other at 0 V, solve the conductance matrix (dense Gaussian elimination;
//! a board has at most a few hundred nets) and read the voltage back.

use std::collections::HashMap;

/// Lowest resistance an element gets, so that shorts stay solvable.
pub const MIN_OHMS: f32 = 1e-3;
/// Over-range of a typical handheld DMM (20 MΩ range).
pub const OVER_RANGE_OHMS: f32 = 20e6;

/// One resistance between two nets.
#[derive(Debug, Clone, PartialEq)]
pub struct Element {
    pub a: String,
    pub b: String,
    pub ohms: f32,
    /// Part the resistance belongs to (for explanations and tests).
    pub part: String,
}

#[derive(Debug, Default)]
pub struct Network {
    nodes: HashMap<String, usize>,
    /// (node a, node b, conductance in siemens)
    edges: Vec<(usize, usize, f64)>,
}

impl Network {
    pub fn new(elements: &[Element]) -> Self {
        let mut n = Network::default();
        for e in elements {
            if e.a == e.b {
                continue;
            }
            let a = n.node(&e.a);
            let b = n.node(&e.b);
            n.edges.push((a, b, 1.0 / f64::from(e.ohms.max(MIN_OHMS))));
        }
        n
    }

    fn node(&mut self, name: &str) -> usize {
        let next = self.nodes.len();
        *self.nodes.entry(name.to_string()).or_insert(next)
    }

    /// Resistance between two nets, or `None` when they are not connected
    /// (or only through more than the meter's range).
    pub fn resistance(&self, from: &str, to: &str) -> Option<f32> {
        if from == to {
            return Some(0.0);
        }
        let (&a, &b) = (self.nodes.get(from)?, self.nodes.get(to)?);
        // Nodes reachable from `a`; only those enter the matrix, so floating
        // islands do not make it singular.
        let reach = self.reachable(a);
        if !reach[b] {
            return None;
        }
        // Unknowns: every reachable node except `b` (held at 0 V).
        let mut index = vec![usize::MAX; self.nodes.len()];
        let mut k = 0;
        for (i, r) in reach.iter().enumerate() {
            if *r && i != b {
                index[i] = k;
                k += 1;
            }
        }
        let mut g = vec![vec![0.0f64; k + 1]; k]; // augmented [G | I]
        for &(x, y, s) in &self.edges {
            if !reach[x] {
                continue;
            }
            let (ix, iy) = (index[x], index[y]);
            if ix != usize::MAX {
                g[ix][ix] += s;
            }
            if iy != usize::MAX {
                g[iy][iy] += s;
            }
            if ix != usize::MAX && iy != usize::MAX {
                g[ix][iy] -= s;
                g[iy][ix] -= s;
            }
        }
        g[index[a]][k] = 1.0;
        let v = solve(g)?;
        let ohms = v[index[a]] as f32;
        (ohms.is_finite() && ohms <= OVER_RANGE_OHMS).then_some(ohms.max(0.0))
    }

    fn reachable(&self, start: usize) -> Vec<bool> {
        let mut seen = vec![false; self.nodes.len()];
        let mut stack = vec![start];
        seen[start] = true;
        while let Some(n) = stack.pop() {
            for &(x, y, _) in &self.edges {
                let other = if x == n {
                    y
                } else if y == n {
                    x
                } else {
                    continue;
                };
                if !seen[other] {
                    seen[other] = true;
                    stack.push(other);
                }
            }
        }
        seen
    }
}

/// Gaussian elimination with partial pivoting on an augmented matrix.
fn solve(mut m: Vec<Vec<f64>>) -> Option<Vec<f64>> {
    let n = m.len();
    for col in 0..n {
        let piv = (col..n).max_by(|&i, &j| m[i][col].abs().total_cmp(&m[j][col].abs()))?;
        if m[piv][col].abs() < 1e-18 {
            return None;
        }
        m.swap(col, piv);
        let (top, rest) = m.split_at_mut(col + 1);
        let pivot = &top[col];
        for r in rest {
            let f = r[col] / pivot[col];
            if f != 0.0 {
                for (x, p) in r[col..].iter_mut().zip(&pivot[col..]) {
                    *x -= f * p;
                }
            }
        }
    }
    let mut x = vec![0.0; n];
    for row in (0..n).rev() {
        let s: f64 = (row + 1..n).map(|c| m[row][c] * x[c]).sum();
        x[row] = (m[row][n] - s) / m[row][row];
    }
    Some(x)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn el(a: &str, b: &str, ohms: f32) -> Element {
        Element {
            a: a.into(),
            b: b.into(),
            ohms,
            part: format!("{a}-{b}"),
        }
    }

    fn close(x: Option<f32>, want: f32) -> bool {
        x.is_some_and(|x| (x - want).abs() <= want * 1e-4 + 1e-3)
    }

    #[test]
    fn series_and_parallel() {
        let n = Network::new(&[el("A", "B", 100.0), el("B", "C", 200.0)]);
        assert!(close(n.resistance("A", "C"), 300.0));
        assert!(close(n.resistance("C", "A"), 300.0));
        let n = Network::new(&[el("A", "B", 100.0), el("A", "B", 100.0)]);
        assert!(close(n.resistance("A", "B"), 50.0));
    }

    #[test]
    fn bridge_with_floating_island() {
        // Wheatstone bridge, balanced: the middle resistor carries nothing.
        let n = Network::new(&[
            el("T", "L", 100.0),
            el("T", "R", 100.0),
            el("L", "B", 100.0),
            el("R", "B", 100.0),
            el("L", "R", 1.0),
            el("X", "Y", 5.0),
        ]);
        assert!(close(n.resistance("T", "B"), 100.0));
        assert_eq!(n.resistance("T", "X"), None);
        assert_eq!(n.resistance("T", "nowhere"), None);
    }

    #[test]
    fn shorts_and_over_range() {
        let n = Network::new(&[el("A", "B", 0.0), el("B", "C", 50e6)]);
        assert!(n.resistance("A", "B").unwrap() < 0.01);
        assert_eq!(n.resistance("A", "C"), None);
    }
}
