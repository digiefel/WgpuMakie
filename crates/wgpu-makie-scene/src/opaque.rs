//! Which plots hide what is behind them everywhere. The renderer draws such a plot in a faster way.

use wgpu_makie_proto::{ColorSource, ColormapData, MeshData, PrimitiveKind, TextureFormatKind};

/// Whether each marker, line or mesh of a plot hides what is behind it.
pub fn is_opaque(primitive: &PrimitiveKind) -> bool {
    match primitive {
        PrimitiveKind::Lines(d) => opaque_colors(&d.colors, d.colormap.as_ref()),
        PrimitiveKind::Scatter(d) => {
            let stroke = d.strokewidth == 0.0 || opaque_colors(&d.strokecolor, None);
            // `fs_opaque` of `sprites.wgsl` doesn't draw pictures.
            let picture = matches!(d.colors, ColorSource::Texture2D { .. });
            !picture && opaque_colors(&d.colors, d.colormap.as_ref()) && stroke && d.glowwidth <= 0.0
        }
        PrimitiveKind::Mesh(d) => opaque_mesh(d),
        PrimitiveKind::MeshScatter(d) => opaque_colors(&d.colors, d.colormap.as_ref()),
        PrimitiveKind::Voxels(d) => match &d.colormap {
            _ if !d.palette_rgba.is_empty() => d.palette_rgba.iter().all(shown_or_hidden),
            Some(map) => map.rgba.bytes.chunks_exact(4).all(|c| c[3] == 255),
            None => true,
        },
        PrimitiveKind::Text(_) | PrimitiveKind::Volume(_) => false,
    }
}

fn shown_or_hidden(color: &[f32; 4]) -> bool {
    color[3] >= 1.0 || color[3] <= 0.0
}

/// Whether every colour of a plot is opaque. A colour that is fully transparent, such as Makie's default
/// for missing values, also counts: what has it is left out.
fn opaque_colors(colors: &ColorSource, colormap: Option<&ColormapData>) -> bool {
    match colors {
        ColorSource::Uniform { rgba } => rgba[3] >= 1.0,
        ColorSource::PerVertexRgba { data } => data.as_f32().is_ok_and(|c| c.chunks_exact(4).all(|c| c[3] >= 1.0)),
        ColorSource::PerVertexScalar { .. } | ColorSource::Texture2D { format: TextureFormatKind::R32f, .. } => colormap.is_some_and(|map| {
            map.rgba.bytes.chunks_exact(4).all(|c| c[3] == 255) && [&map.lowclip, &map.highclip, &map.nan_color].into_iter().all(shown_or_hidden)
        }),
        ColorSource::Texture2D { format: TextureFormatKind::Rgba8, data, .. } => data.as_u8_slice().chunks_exact(4).all(|c| c[3] == 255),
    }
}

/// The colours of the corners of a mesh are blended across a triangle, and so are those of a picture on it. So a
/// corner or a place in the picture without a colour, such as one with a missing value, leaves a hole.
fn opaque_mesh(data: &MeshData) -> bool {
    let holes = match (&data.colors, &data.colormap) {
        (ColorSource::PerVertexScalar { data } | ColorSource::Texture2D { format: TextureFormatKind::R32f, data, .. }, Some(map)) => {
            [&map.lowclip, &map.highclip].into_iter().any(|color| color[3] < 1.0)
                || (map.nan_color[3] < 1.0 && data.as_f32().is_ok_and(|values| values.iter().any(|value| value.is_nan())))
        }
        _ => false,
    };
    !holes && opaque_colors(&data.colors, data.colormap.as_ref())
}
