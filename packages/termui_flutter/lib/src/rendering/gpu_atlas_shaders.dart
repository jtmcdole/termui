import 'dart:typed_data';

/// Shared instanced terminal atlas shaders and geometry helpers for both
/// Web (`WebGL2` GLSL ES 3.00) and Native Desktop (`flutter_gpu` / Impeller
/// GLSL 460).
///
/// The single instanced quad program handles:
/// - `BoxFit.cover` wallpaper quads (when no background shader is active)
/// - Default terminal background fill (`modeFlags = 1.0`)
/// - Staged `bg`, `fg`, `emoji`, `italic` (+ synthetic bold-italic), and `deco`
///   atlas quads (`modeFlags = 0.0`)
/// - Coalesced Kitty graphics textured quads (`modeFlags = 0.0`, Kitty texture)
/// - `outOfBoundsDimming` scrim and 1 px border quads (`modeFlags = 1.0`)
abstract final class GpuAtlasShaders {
  /// Reflected uniform block name bound by Impeller (`flutter_gpu`).
  static const String uniformBlockName = 'AtlasUniforms';

  /// Uniform name for the physical viewport size (`vec2`) on WebGL2.
  static const String viewportUniformName = 'u_viewport_size';

  /// Sampler uniform name for the bound atlas, Kitty, or wallpaper texture.
  static const String atlasSamplerName = 'u_atlas';

  /// Impeller shader bundle vertex shader entry name.
  static const String impellerVertexName = 'GpuAtlasVertex';

  /// Impeller shader bundle fragment shader entry name.
  static const String impellerFragmentName = 'GpuAtlasFragment';

  /// Byte size of the Impeller `std140` `AtlasUniforms` UBO (`vec2` + `vec2`).
  static const int impellerUniformByteLength = 16;

  /// Vertex attribute name for unit quad corner `[0, 1]^2` (`loc 0`).
  static const String attrCorner = 'a_corner';

  /// Vertex attribute name for per-instance destination rect (`loc 1`).
  static const String attrDstRect = 'a_dst_rect';

  /// Vertex attribute name for per-instance normalized UV rect (`loc 2`).
  static const String attrUvRect = 'a_uv_rect';

  /// Vertex attribute name for per-instance premultiplied RGBA color (`loc 3`).
  static const String attrColor = 'a_color';

  /// Vertex attribute name for per-instance shear, mode flags, and rotation (`loc 4`).
  ///
  /// Layout: `(shearSlopeX, shearOriginY, modeFlags, rotationRad)`.
  static const String attrExtra = 'a_extra';

  /// 6-vertex (2-triangle) unit quad in `[0, 1]^2` for `loc 0` (`a_corner`).
  ///
  /// Counter-clockwise winding in screen coordinates:
  /// `(0,0) -> (1,0) -> (0,1)` and `(1,0) -> (1,1) -> (0,1)`.
  static final Float32List unitQuadVertices = Float32List.fromList(
    const <double>[
      0.0, 0.0, // top-left
      1.0, 0.0, // top-right
      0.0, 1.0, // bottom-left
      1.0, 0.0, // top-right
      1.0, 1.0, // bottom-right
      0.0, 1.0, // bottom-left
    ],
  );

  /// Computes normalized `(u0, v0, u1, v1)` texture coordinates matching
  /// Flutter's `BoxFit.cover` centered inside `[viewportWidth] x [viewportHeight]`.
  static ({double u0, double v0, double u1, double v1}) computeCoverUvRect({
    required double imageWidth,
    required double imageHeight,
    required double viewportWidth,
    required double viewportHeight,
  }) {
    if (imageWidth <= 0.0 ||
        imageHeight <= 0.0 ||
        viewportWidth <= 0.0 ||
        viewportHeight <= 0.0) {
      return (u0: 0.0, v0: 0.0, u1: 1.0, v1: 1.0);
    }
    final imageAspect = imageWidth / imageHeight;
    final viewportAspect = viewportWidth / viewportHeight;
    if (imageAspect > viewportAspect) {
      final visibleWidthFraction = viewportAspect / imageAspect;
      final inset = (1.0 - visibleWidthFraction) * 0.5;
      return (u0: inset, v0: 0.0, u1: 1.0 - inset, v1: 1.0);
    }
    final visibleHeightFraction = imageAspect / viewportAspect;
    final inset = (1.0 - visibleHeightFraction) * 0.5;
    return (u0: 0.0, v0: inset, u1: 1.0, v1: 1.0 - inset);
  }

  /// Packs a single untinted textured quad (such as a `BoxFit.cover` wallpaper
  /// or Kitty graphics quad) into [out] at offset `0` (`16` floats).
  static void writeTexturedQuadInstance(
    Float32List out, {
    required double dstX,
    required double dstY,
    required double dstWidth,
    required double dstHeight,
    required double u0,
    required double v0,
    required double u1,
    required double v1,
  }) {
    out[0] = dstX;
    out[1] = dstY;
    out[2] = dstWidth;
    out[3] = dstHeight;
    out[4] = u0;
    out[5] = v0;
    out[6] = u1;
    out[7] = v1;
    out[8] = 1.0;
    out[9] = 1.0;
    out[10] = 1.0;
    out[11] = 1.0;
    out[12] = 0.0;
    out[13] = 0.0;
    out[14] = 0.0;
    out[15] = 0.0;
  }

  /// WebGL2 GLSL ES 3.00 instanced atlas vertex shader.
  static const String webgl2VertexSource =
      '''
#version 300 es
precision highp float;

uniform vec2 $viewportUniformName;

layout(location = 0) in vec2 $attrCorner;
layout(location = 1) in vec4 $attrDstRect;
layout(location = 2) in vec4 $attrUvRect;
layout(location = 3) in vec4 $attrColor;
layout(location = 4) in vec4 $attrExtra;

out vec2 v_uv;
out vec4 v_color;
out float v_mode;

void main() {
  vec2 pos = $attrDstRect.xy + $attrCorner * $attrDstRect.zw;
  pos.x += $attrExtra.x * (pos.y - $attrExtra.y);
  if ($attrExtra.w != 0.0) {
    vec2 center = $attrDstRect.xy + $attrDstRect.zw * 0.5;
    vec2 rel = pos - center;
    float c = cos($attrExtra.w);
    float s = sin($attrExtra.w);
    pos = center + vec2(rel.x * c - rel.y * s, rel.x * s + rel.y * c);
  }
  vec2 ndc = vec2(
    (pos.x / $viewportUniformName.x) * 2.0 - 1.0,
    1.0 - (pos.y / $viewportUniformName.y) * 2.0
  );
  gl_Position = vec4(ndc, 0.0, 1.0);
  v_uv = mix($attrUvRect.xy, $attrUvRect.zw, $attrCorner);
  v_color = $attrColor;
  v_mode = $attrExtra.z;
}
''';

  /// WebGL2 GLSL ES 3.00 instanced atlas fragment shader.
  ///
  /// Outputs premultiplied RGBA compatible with `gl.blendFunc(ONE, ONE_MINUS_SRC_ALPHA)`.
  static const String webgl2FragmentSource =
      '''
#version 300 es
precision highp float;

uniform sampler2D $atlasSamplerName;

in vec2 v_uv;
in vec4 v_color;
in float v_mode;

out vec4 out_frag_color;

void main() {
  if (v_mode >= 0.5) {
    out_frag_color = v_color;
    return;
  }
  out_frag_color = texture($atlasSamplerName, v_uv) * v_color;
}
''';

  /// Impeller (`flutter_gpu`) GLSL 460 instanced atlas vertex shader.
  static const String impellerVertexSource =
      '''
#version 460 core

layout(set = 0, binding = 0, std140) uniform $uniformBlockName {
  vec2 $viewportUniformName;
  vec2 _pad0;
};

layout(location = 0) in vec2 $attrCorner;
layout(location = 1) in vec4 $attrDstRect;
layout(location = 2) in vec4 $attrUvRect;
layout(location = 3) in vec4 $attrColor;
layout(location = 4) in vec4 $attrExtra;

layout(location = 0) out vec2 v_uv;
layout(location = 1) out vec4 v_color;
layout(location = 2) out float v_mode;

void main() {
  vec2 pos = $attrDstRect.xy + $attrCorner * $attrDstRect.zw;
  pos.x += $attrExtra.x * (pos.y - $attrExtra.y);
  if ($attrExtra.w != 0.0) {
    vec2 center = $attrDstRect.xy + $attrDstRect.zw * 0.5;
    vec2 rel = pos - center;
    float c = cos($attrExtra.w);
    float s = sin($attrExtra.w);
    pos = center + vec2(rel.x * c - rel.y * s, rel.x * s + rel.y * c);
  }
  vec2 ndc = vec2(
    (pos.x / $viewportUniformName.x) * 2.0 - 1.0,
    1.0 - (pos.y / $viewportUniformName.y) * 2.0
  );
  gl_Position = vec4(ndc, 0.0, 1.0);
  v_uv = mix($attrUvRect.xy, $attrUvRect.zw, $attrCorner);
  v_color = $attrColor;
  v_mode = $attrExtra.z;
}
''';

  /// Impeller shader bundle vertex shader entry name for RGB24 -> RGBA32 GPU unpack.
  static const String impellerRgb24UnpackVertexName = 'Rgb24UnpackVertex';

  /// Impeller shader bundle fragment shader entry name for RGB24 -> RGBA32 GPU unpack.
  static const String impellerRgb24UnpackFragmentName = 'Rgb24UnpackFragment';

  /// Reflected uniform block name for the RGB24 GPU unpack shader (`vec4 u_dims`).
  static const String rgb24UnpackUniformBlockName = 'Rgb24UnpackUniforms';

  /// Sampler uniform name for the packed RGB24 staging texture.
  static const String rgb24UnpackSamplerName = 'u_packed_rgb';

  /// Byte size of the Impeller `std140` `Rgb24UnpackUniforms` UBO (`vec4`).
  static const int rgb24UnpackUniformByteLength = 16;

  /// Impeller (`flutter_gpu`) GLSL 460 fragment shader.
  static const String impellerFragmentSource =
      '''
#version 460 core

layout(set = 0, binding = 1) uniform sampler2D $atlasSamplerName;

layout(location = 0) in vec2 v_uv;
layout(location = 1) in vec4 v_color;
layout(location = 2) in float v_mode;

layout(location = 0) out vec4 out_frag_color;

void main() {
  if (v_mode >= 0.5) {
    out_frag_color = v_color;
    return;
  }
  out_frag_color = texture($atlasSamplerName, v_uv) * v_color;
}
''';

  /// Impeller (`flutter_gpu`) GLSL 460 vertex shader for fullscreen RGB24 -> RGBA32
  /// GPU texture unpacking using the shared `[0, 1]^2` unit quad.
  static const String impellerRgb24UnpackVertexSource =
      '''
#version 460 core

layout(location = 0) in vec2 $attrCorner;

layout(location = 0) out vec2 v_uv;

void main() {
  vec2 ndc = vec2($attrCorner.x * 2.0 - 1.0, 1.0 - $attrCorner.y * 2.0);
  gl_Position = vec4(ndc, 0.0, 1.0);
  v_uv = $attrCorner;
}
''';

  /// Impeller (`flutter_gpu`) GLSL 460 fragment shader that unpacks tightly
  /// packed 24-bit RGB bytes stored in an `r8g8b8a8UNormInt` staging texture
  /// (`u_packed_rgb`) into opaque RGBA32 (`alpha = 1.0`).
  ///
  /// `u_dims` encodes `(dstWidth, dstHeight, packedWidth, packedShift)`:
  /// - `packedShift == 0`: row-aligned fast path (`(dstWidth & 3) == 0`),
  ///   zero integer division/modulo.
  /// - `packedShift > 0`: power-of-2 linear packing (`packedWidth = 1 << shift`,
  ///   `shift` in `11..13`), replacing div/mod with single-cycle bitops.
  ///
  /// Both `w0` and clamped `w1` `texelFetch`es are hoisted concurrently and
  /// selected branchlessly to avoid wavefront/warp divergence across 4-pixel
  /// RGB24 lane cycles.
  static const String impellerRgb24UnpackFragmentSource =
      '''
#version 460 core

layout(set = 0, binding = 0, std140) uniform $rgb24UnpackUniformBlockName {
  vec4 u_dims;
};

layout(set = 0, binding = 1) uniform sampler2D $rgb24UnpackSamplerName;

layout(location = 0) in vec2 v_uv;

layout(location = 0) out vec4 out_frag_color;

void main() {
  uint dstW = uint(u_dims.x);
  uint dstH = uint(u_dims.y);
  uint packedW = uint(u_dims.z);
  uint shift = uint(u_dims.w);
  uint px = clamp(uint(floor(v_uv.x * u_dims.x)), 0u, dstW - 1u);
  uint py = clamp(uint(floor(v_uv.y * u_dims.y)), 0u, dstH - 1u);

  ivec2 c0;
  ivec2 c1;
  uint lane;
  if (shift == 0u) {
    uint rowByte = px * 3u;
    uint tx0 = rowByte >> 2u;
    uint tx1 = min(tx0 + 1u, packedW - 1u);
    lane = rowByte & 3u;
    c0 = ivec2(int(tx0), int(py));
    c1 = ivec2(int(tx1), int(py));
  } else {
    uint byteIdx = (py * dstW + px) * 3u;
    uint t0 = byteIdx >> 2u;
    uint lastTexel = ((dstW * dstH * 3u + 3u) >> 2u) - 1u;
    uint t1 = min(t0 + 1u, lastTexel);
    uint mask = (1u << shift) - 1u;
    lane = byteIdx & 3u;
    c0 = ivec2(int(t0 & mask), int(t0 >> shift));
    c1 = ivec2(int(t1 & mask), int(t1 >> shift));
  }

  vec4 w0 = texelFetch($rgb24UnpackSamplerName, c0, 0);
  vec4 w1 = texelFetch($rgb24UnpackSamplerName, c1, 0);

  bool odd = (lane & 1u) != 0u;
  vec3 lo = odd ? w0.gba : w0.rgb;
  vec3 hi = odd ? vec3(w0.a, w1.r, w1.g) : vec3(w0.b, w0.a, w1.r);
  vec3 rgb = ((lane & 2u) == 0u) ? lo : hi;
  out_frag_color = vec4(rgb, 1.0);
}
''';
}
