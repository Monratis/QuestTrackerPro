//! Stage-1 sample: the mesh of one ADT tile from a .geo file (export.py), with the numbers the plan asks for:
//! polygons, packed compressed size, build time, how much of the ground has more than one level.
//! Usage: meshgen <in.geo> <out.mesh>

use std::io::Write;
use std::time::Instant;

use flate2::{Compression, write::ZlibEncoder};
use glam::{UVec3, Vec3, Vec3A};
use rayon::prelude::*;
use rerecast::{Aabb3d, AreaType, BuildContoursFlags, ConfigBuilder, HeightfieldBuilder, PolygonNavmesh, TriMesh};

const SPLIT: usize = 4; // build tiles per ADT side
const BUILD_VOXELS: u16 = 256; // voxels per build tile side (about 0.52 yd)
const RADIUS: f32 = 0.5;
const SLOPE: f32 = 50.0;
const WATER: AreaType = AreaType(2);
const ROAD: u8 = 5; // ground on a road (export.py): polygons of its own

struct Geo {
    tris: Vec<[Vec3A; 3]>,
    area: Vec<u8>,
    min: (f32, f32),
    max: (f32, f32),
}

fn read(path: &str) -> Geo {
    let data = std::fs::read(path).expect("geometry file");
    assert_eq!(&data[..4], b"QGEO");
    let f = |at: usize| f32::from_le_bytes(data[at..at + 4].try_into().unwrap());
    let count = u32::from_le_bytes(data[4..8].try_into().unwrap()) as usize;
    let tris = (0..count)
        .map(|i| {
            let at = 24 + i * 36;
            let v = |k: usize| Vec3A::new(f(at + k * 12), f(at + k * 12 + 4), f(at + k * 12 + 8));
            [v(0), v(1), v(2)]
        })
        .collect();
    Geo { tris, area: data[24 + count * 36..].to_vec(), min: (f(8), f(12)), max: (f(16), f(20)) }
}

fn build(geo: &Geo, tx: usize, tz: usize) -> Option<PolygonNavmesh> {
    let side = (geo.max.0 - geo.min.0) / SPLIT as f32;
    let cs = side / BUILD_VOXELS as f32;
    let base = ConfigBuilder {
        agent_radius: RADIUS,
        cell_size_fraction: RADIUS / cs,
        cell_height_fraction: RADIUS / 0.2,
        agent_height: 2.0,
        walkable_climb: 1.0,
        walkable_slope_angle: SLOPE.to_radians(),
        min_region_size: 8,
        merge_region_size: 20,
        edge_max_len_factor: 40,
        max_simplification_error: std::env::var("MESH_ERR").ok().and_then(|v| v.parse().ok()).unwrap_or(1.5),
        max_vertices_per_polygon: 6,
        tile_size: BUILD_VOXELS,
        tiling: true,
        contour_flags: BuildContoursFlags::TESSELLATE_SOLID_WALL_EDGES | BuildContoursFlags::TESSELLATE_AREA_EDGES,
        ..Default::default()
    };
    let x0 = geo.min.0 + tx as f32 * side;
    let z0 = geo.min.1 + tz as f32 * side;
    let pad = (RADIUS / cs).ceil() * cs + 3.0 * cs;
    let inside = |t: &[Vec3A; 3]| {
        let lo = t[0].min(t[1]).min(t[2]);
        let hi = t[0].max(t[1]).max(t[2]);
        hi.x >= x0 - pad && lo.x <= x0 + side + pad && hi.z >= z0 - pad && lo.z <= z0 + side + pad
    };
    let mut mesh = TriMesh { vertices: Vec::new(), indices: Vec::new(), area_types: Vec::new() };
    let mut water = Vec::new();
    for (t, &kind) in geo.tris.iter().zip(&geo.area) {
        if !inside(t) {
            continue;
        }
        let n = mesh.vertices.len() as u32;
        mesh.vertices.extend_from_slice(t);
        mesh.indices.push(UVec3::new(n, n + 1, n + 2));
        mesh.area_types.push(AreaType::NOT_WALKABLE);
        water.push(kind);
    }
    if mesh.indices.is_empty() {
        return None;
    }
    mesh.mark_walkable_triangles(SLOPE.to_radians());
    for (a, &kind) in mesh.area_types.iter_mut().zip(&water) {
        if kind == 2 {
            *a = WATER;
        } else if kind == BURIED || kind == CLOSED {
            *a = AreaType::NOT_WALKABLE;
        } else if kind == ROAD && *a != AreaType::NOT_WALKABLE {
            *a = AreaType(ROAD);
        }
    }
    let span = mesh.compute_aabb().unwrap();
    let aabb = Aabb3d {
        min: Vec3::new(x0 - pad, span.min.y, z0 - pad),
        max: Vec3::new(x0 + side + pad, span.max.y, z0 + side + pad),
    };
    let config = ConfigBuilder { aabb, ..base }.build();
    let mut field = HeightfieldBuilder { aabb, cell_size: config.cell_size, cell_height: config.cell_height }
        .build()
        .expect("heightfield");
    field.rasterize_triangles(&mesh, config.walkable_climb).expect("rasterize");
    field.filter_low_hanging_walkable_obstacles(config.walkable_climb);
    // (one cell more for ledges alone: with cells this small, two of them across a walkable slope rise past the climb,
    // and slopes from about 44 degrees were cut off as ledges)
    field.filter_ledge_spans(config.walkable_height, config.walkable_climb + 1);
    field.filter_walkable_low_height_spans(config.walkable_height);
    let mut compact = field.into_compact(config.walkable_height, config.walkable_climb).expect("compact");
    compact.erode_walkable_area(config.walkable_radius);
    compact.build_distance_field();
    compact
        .build_regions(config.border_size, config.min_region_area, config.merge_region_area)
        .expect("regions");
    let contours = compact.build_contours(config.max_simplification_error, config.max_edge_len, config.contour_flags);
    contours.into_polygon_mesh(config.max_vertices_per_polygon).ok()
}

/// Walkable islands nobody can get to (tops of rocks, insides of trunks) are marked gone (area 0): polygons are joined
/// through shared edges, across build tiles where border edges lie on each other; an island stays when it is big or
/// reaches the edge of the ADT (the next one may lead there). -> polygons marked.
/// A way between two polygons: (one, the other, the two ends of the shared stretch of edge).
type Link = (usize, usize, Vec3, Vec3);

fn drop_islands(parts: &mut [PolygonNavmesh], geo: &Geo) -> (usize, Vec<Link>) {
    let mut links: Vec<Link> = Vec::new();
    const KEEP: f32 = 2000.0; // square yards
    let mut first = vec![0usize];
    for m in parts.iter() {
        first.push(first.last().unwrap() + m.polygon_count());
    }
    let mut parent: Vec<usize> = (0..*first.last().unwrap()).collect();
    fn find(p: &mut [usize], mut i: usize) -> usize {
        while p[i] != i {
            p[i] = p[p[i]];
            i = p[i];
        }
        i
    }
    let mut size = vec![0.0f32; parent.len()];
    let mut edge = vec![false; parent.len()];
    // open edges lying on a build tile's border: (line key) -> (polygon, from, to, height)
    let mut seams: std::collections::HashMap<(u8, i64), Vec<(usize, f32, f32, Vec3, Vec3)>> = Default::default();
    for (t, m) in parts.iter().enumerate() {
        let nvp = m.max_vertices_per_polygon as usize;
        let at = |i: u16| {
            let v = m.vertices[i as usize];
            m.aabb.min + Vec3::new(v.x as f32 * m.cell_size, v.y as f32 * m.cell_height, v.z as f32 * m.cell_size)
        };
        let side = (geo.max.0 - geo.min.0) / SPLIT as f32;
        for (p, idx) in m.polygons().enumerate() {
            let idx: Vec<u16> = idx.collect();
            let me = first[t] + p;
            for k in 0..idx.len() {
                let (a, b) = (at(idx[k]), at(idx[(k + 1) % idx.len()]));
                size[me] += 0.5 * (a.x * b.z - b.x * a.z);
                let n = m.polygon_neighbors[p * nvp + k];
                if (n as usize) < m.polygon_count() {
                    let (x, y) = (find(&mut parent, me), find(&mut parent, first[t] + n as usize));
                    parent[x] = y;
                    if (n as usize) > p {
                        links.push((me, first[t] + n as usize, a, b));
                    }
                    continue;
                }
                for (axis, origin) in [(0u8, geo.min.0), (1u8, geo.min.1)] {
                    let (u, v, along0, along1) =
                        if axis == 0 { (a.x, b.x, a.z, b.z) } else { (a.z, b.z, a.x, b.x) };
                    let line = ((u - origin) / side).round();
                    if (u - origin - line * side).abs() < 0.55 && (v - origin - line * side).abs() < 0.55 {
                        if line == 0.0 || line == SPLIT as f32 {
                            edge[me] = true;
                        } else {
                            let (from, to) = if along0 <= along1 { (a, b) } else { (b, a) };
                            seams.entry((axis, line as i64)).or_default().push((
                                me,
                                along0.min(along1),
                                along0.max(along1),
                                from,
                                to,
                            ));
                        }
                    }
                }
            }
            size[me] = size[me].abs();
        }
    }
    for list in seams.values() {
        for (i, a) in list.iter().enumerate() {
            for b in &list[i + 1..] {
                let (lo, hi) = (a.1.max(b.1), a.2.min(b.2));
                if a.0 == b.0 || hi - lo < 0.3 {
                    continue;
                }
                // (the point of an edge at a place along the seam)
                let on = |e: &(usize, f32, f32, Vec3, Vec3), s: f32| {
                    e.3.lerp(e.4, ((s - e.1) / (e.2 - e.1).max(1e-3)).clamp(0.0, 1.0))
                };
                // (two straightened edges over one slope: close at either end, or crossing on the way)
                let (first, last) = (on(a, lo).y - on(b, lo).y, on(a, hi).y - on(b, hi).y);
                if first * last < 0.0 || first.abs() < 1.2 || last.abs() < 1.2 {
                    let (x, y) = (find(&mut parent, a.0), find(&mut parent, b.0));
                    parent[x] = y;
                    links.push((a.0, b.0, on(a, lo), on(a, hi)));
                }
            }
        }
    }
    let mut total = vec![0.0f32; parent.len()];
    let mut open = vec![false; parent.len()];
    for i in 0..parent.len() {
        let r = find(&mut parent, i);
        total[r] += size[i];
        open[r] |= edge[i];
    }
    let mut dropped = 0;
    for (t, m) in parts.iter_mut().enumerate() {
        for p in 0..m.areas.len() {
            let r = find(&mut parent, first[t] + p);
            if total[r] < KEEP && !open[r] {
                m.areas[p] = AreaType(0);
                dropped += 1;
            }
        }
    }
    (dropped, links)
}

const BURIED: u8 = 3;
const CLOSED: u8 = 4; // a closed zone border (export.py)

/// Ground one cannot be on: the first surface above it faces up, so it lies inside a closed solid or under the ground
/// (the flat land under Stormwind's streets, the canyon floor inside a rock, the bed of a canal under its water).
/// Judged at the centre of each triangle and three points towards its corners; the triangle gets area BURIED.
fn bury(geo: &mut Geo) -> usize {
    const CELL: f32 = 4.0;
    const GAP: f32 = 0.6; // yards: closer above than this is the same surface (rugs, road decals)
    let n = (((geo.max.0 - geo.min.0) / CELL).ceil() as i64 + 8) as usize;
    let index = |v: f32, min: f32| (((v - min) / CELL).floor() as i64 + 4).clamp(0, n as i64 - 1) as usize;
    let mut bins: Vec<Vec<u32>> = vec![Vec::new(); n * n];
    for (i, t) in geo.tris.iter().enumerate() {
        let lo = t[0].min(t[1]).min(t[2]);
        let hi = t[0].max(t[1]).max(t[2]);
        for x in index(lo.x, geo.min.0)..=index(hi.x, geo.min.0) {
            for z in index(lo.z, geo.min.1)..=index(hi.z, geo.min.1) {
                bins[x * n + z].push(i as u32);
            }
        }
    }
    let up = SLOPE.to_radians().cos();
    let flags: Vec<bool> = geo
        .tris
        .par_iter()
        .map(|t| {
            let normal = (t[1] - t[0]).cross(t[2] - t[0]).normalize_or_zero();
            if normal.y <= up {
                return false;
            }
            let mid = (t[0] + t[1] + t[2]) / 3.0;
            let samples = [mid, mid.lerp(t[0], 0.6), mid.lerp(t[1], 0.6), mid.lerp(t[2], 0.6)];
            let under = samples
                .iter()
                .filter(|p| {
                    let mut best = f32::MAX;
                    let mut faces_up = false;
                    for &k in &bins[index(p.x, geo.min.0) * n + index(p.z, geo.min.1)] {
                        let [a, b, c] = geo.tris[k as usize];
                        let d = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z);
                        if d.abs() < 1e-6 {
                            continue;
                        }
                        let u = ((b.z - c.z) * (p.x - c.x) + (c.x - b.x) * (p.z - c.z)) / d;
                        let v = ((c.z - a.z) * (p.x - c.x) + (a.x - c.x) * (p.z - c.z)) / d;
                        let w = 1.0 - u - v;
                        if u < -1e-4 || v < -1e-4 || w < -1e-4 {
                            continue;
                        }
                        let y = u * a.y + v * b.y + w * c.y;
                        if y > p.y + GAP && y < best {
                            best = y;
                            faces_up = (b - a).cross(c - a).y > 0.0;
                        }
                    }
                    faces_up
                })
                .count();
            under >= 3
        })
        .collect();
    let mut count = 0;
    for (kind, buried) in geo.area.iter_mut().zip(flags) {
        if buried {
            *kind = BURIED;
            count += 1;
        }
    }
    count
}

fn varint(out: &mut Vec<u8>, v: i64) {
    let mut u = ((v << 1) ^ (v >> 63)) as u64;
    while u >= 128 {
        out.push(u as u8 | 128);
        u >>= 7;
    }
    out.push(u as u8);
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let geo = read(&args[1]);
    let start = Instant::now();
    let mut geo = geo;
    let buried = bury(&mut geo);
    let parts: Vec<PolygonNavmesh> = (0..SPLIT * SPLIT)
        .into_par_iter()
        .filter_map(|i| build(&geo, i % SPLIT, i / SPLIT))
        .collect();
    let took = start.elapsed().as_secs_f32();
    let mut parts = parts;
    let (dropped, links) = drop_islands(&mut parts, &geo);

    let mut verts: Vec<Vec3> = Vec::new();
    let mut polys: Vec<(u8, Vec<usize>)> = Vec::new();
    let mut packed = Vec::new();
    for m in &parts {
        let first = verts.len();
        let (mut px, mut py, mut pz) = (0i64, 0i64, 0i64);
        let gone = |p: usize| m.areas[p].0 == 0;
        let mut number = vec![usize::MAX; m.vertices.len()];
        let mut order = Vec::new();
        for (p, idx) in m.polygons().enumerate() {
            if !gone(p) {
                for i in idx {
                    if number[i as usize] == usize::MAX {
                        number[i as usize] = order.len();
                        order.push(i as usize);
                    }
                }
            }
        }
        for v in &m.vertices {
            verts.push(m.aabb.min + Vec3::new(v.x as f32 * m.cell_size, v.y as f32 * m.cell_height, v.z as f32 * m.cell_size));
        }
        varint(&mut packed, order.len() as i64);
        for &i in &order {
            let w = verts[first + i];
            let (x, y, z) = (
                ((w.x - geo.min.0) / 0.133).round() as i64,
                (w.y / 0.25).round() as i64,
                ((w.z - geo.min.1) / 0.133).round() as i64,
            );
            varint(&mut packed, x - px);
            varint(&mut packed, y - py);
            varint(&mut packed, z - pz);
            (px, py, pz) = (x, y, z);
        }
        let mut last = 0i64;
        let mut kept = vec![-1i64; m.polygon_count()];
        for p in 0..m.polygon_count() {
            if !gone(p) {
                kept[p] = kept.iter().take(p).filter(|&&k| k >= 0).count() as i64;
            }
        }
        let nvp = m.max_vertices_per_polygon as usize;
        for (p, idx) in m.polygons().enumerate() {
            if gone(p) {
                polys.push((0, idx.map(|i| first + i as usize).collect()));
                continue;
            }
            let idx: Vec<u16> = idx.collect();
            packed.push(idx.len() as u8);
            for (k, &i) in idx.iter().enumerate() {
                varint(&mut packed, number[i as usize] as i64 - last);
                last = number[i as usize] as i64;
                let n = m.polygon_neighbors[p * nvp + k];
                // (0: no neighbour; negative: a border edge of the build tile, its side; else the kept neighbour)
                let code = if n == PolygonNavmesh::NO_CONNECTION {
                    0
                } else if n & 0x8000 != 0 {
                    -1 - (n & 0x0f) as i64
                } else if kept[n as usize] < 0 {
                    0
                } else {
                    kept[n as usize] - kept[p] + if kept[n as usize] > kept[p] { 0 } else { -1 } + 1
                };
                varint(&mut packed, code);
            }
            packed.push(m.areas[p].0);
            polys.push((m.areas[p].0, idx.iter().map(|&i| first + i as usize).collect()));
        }
    }
    let mut zip = ZlibEncoder::new(Vec::new(), Compression::best());
    zip.write_all(&packed).unwrap();
    let zipped = zip.finish().unwrap().len();

    // Share of walkable points with more than one level (4 yard samples).
    let step = 4.0;
    let n = ((geo.max.0 - geo.min.0) / step) as usize;
    let mut levels: Vec<Vec<f32>> = vec![Vec::new(); n * n];
    for (_, p) in polys.iter().filter(|p| p.0 != 0) {
        let pts: Vec<Vec3> = p.iter().map(|&i| verts[i]).collect();
        let (mut lo, mut hi) = (pts[0], pts[0]);
        for v in &pts {
            lo = lo.min(*v);
            hi = hi.max(*v);
        }
        let cell = |v: f32, min: f32| (((v - min) / step).floor().max(0.0) as usize).min(n - 1);
        for i in cell(lo.x, geo.min.0)..=cell(hi.x, geo.min.0) {
            for j in cell(lo.z, geo.min.1)..=cell(hi.z, geo.min.1) {
                let (x, z) = (geo.min.0 + (i as f32 + 0.5) * step, geo.min.1 + (j as f32 + 0.5) * step);
                let mut sign = 0.0f32;
                let within = (0..pts.len()).all(|k| {
                    let (a, b) = (pts[k], pts[(k + 1) % pts.len()]);
                    let c = (b.x - a.x) * (z - a.z) - (b.z - a.z) * (x - a.x);
                    if sign == 0.0 {
                        sign = c.signum();
                    }
                    c * sign >= 0.0
                });
                if within {
                    let y = pts.iter().map(|v| v.y).sum::<f32>() / pts.len() as f32;
                    let l = &mut levels[i * n + j];
                    if l.iter().all(|h| (h - y).abs() > 2.0) {
                        l.push(y);
                    }
                }
            }
        }
    }
    let walkable = levels.iter().filter(|l| !l.is_empty()).count();
    let multi = levels.iter().filter(|l| l.len() > 1).count();
    println!(
        "buried {buried} dropped {dropped} polygons {} vertices {} packed {} B zipped {} B build {:.1} s; walkable samples {} of {}, several levels {:.1}%",
        polys.iter().filter(|p| p.0 != 0).count(),
        verts.len(),
        packed.len(),
        zipped,
        took,
        walkable,
        n * n,
        100.0 * multi as f32 / walkable.max(1) as f32
    );

    let mut out = std::io::BufWriter::new(std::fs::File::create(&args[2]).unwrap());
    writeln!(out, "b {} {} {} {}", geo.min.0, geo.min.1, geo.max.0, geo.max.1).unwrap();
    for v in &verts {
        writeln!(out, "v {:.2} {:.2} {:.2}", v.x, v.y, v.z).unwrap();
    }
    // (polygon numbers in the file count the dropped ones too)
    for (i, j, a, b) in &links {
        writeln!(out, "l {} {} {:.2} {:.2} {:.2} {:.2} {:.2} {:.2}", i, j, a.x, a.y, a.z, b.x, b.y, b.z).unwrap();
    }
    for (a, p) in &polys {
        let list: Vec<String> = p.iter().map(|i| i.to_string()).collect();
        writeln!(out, "p {} {}", a, list.join(" ")).unwrap();
    }
}
