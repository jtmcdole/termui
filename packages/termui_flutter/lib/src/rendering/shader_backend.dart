import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:source_span/source_span.dart';
import 'package:termui/ui/shader_region.dart';

import 'gpu_atlas_batch.dart';
import 'gpu_frame_watchdog.dart';
import 'shader_spec.dart';

/// Immutable point-in-time GPU diagnostics snapshot exposed by backends
/// implementing [DiagnosableShaderBackend].
final class ShaderBackendDiagnostics {
  /// Number of command buffers currently executing on the GPU.
  final int inFlightFrames;

  /// Configured per-pane cap on concurrent in-flight frames (`0` if uncapped).
  final int maxFramesInFlight;

  /// Cumulative frames skipped due to in-flight GPU backpressure.
  final int backpressureSkips;

  /// Number of backing textures currently allocated across output surfaces/rings.
  final int backingTextureCount;

  /// Number of active pane output surfaces or texture rings retained.
  final int surfaceCount;

  /// Cumulative static terminal scene layer cache hits.
  final int staticCacheHits;

  /// Cumulative static terminal scene layer cache misses.
  final int staticCacheMisses;

  /// Most recent measured GPU submission completion latency in microseconds.
  final int lastGpuCompletionUs;

  /// Whether the most recent synchronous render call returned `null` solely
  /// because of GPU in-flight backpressure (so callers hold the bridge image
  /// instead of re-priming or entering fallback mode).
  final bool lastSyncFrameSkipped;

  /// Optional GPU renderer/adapter description reported by the active backend
  /// (e.g. WebGL2 `UNMASKED_RENDERER_WEBGL`).
  final String? gpuRenderer;

  /// Creates an immutable GPU diagnostics snapshot.
  const ShaderBackendDiagnostics({
    this.inFlightFrames = 0,
    this.maxFramesInFlight = 0,
    this.backpressureSkips = 0,
    this.backingTextureCount = 0,
    this.surfaceCount = 0,
    this.staticCacheHits = 0,
    this.staticCacheMisses = 0,
    this.lastGpuCompletionUs = 0,
    this.lastSyncFrameSkipped = false,
    this.gpuRenderer,
  });
}

/// Optional diagnostic interface implemented by GPU shader backends to report
/// live queue depth, backing texture counts, and GPU completion latency to the
/// Perf HUD and trace recorders.
abstract interface class DiagnosableShaderBackend {
  /// Reads the current backend diagnostics snapshot without allocating GPU work.
  ShaderBackendDiagnostics readDiagnostics();
}

/// Optional capability implemented by GPU shader backends that feed execution
/// timings, command completion callbacks, or context-loss notifications into a
/// [GpuFrameWatchdog].
abstract interface class WatchdogBindableShaderBackend {
  /// Active per-pane GPU watchdog, or `null` when none is bound.
  GpuFrameWatchdog? watchdog;
}

/// Optional capability implemented by GPU shader backends that maintain an
/// internal Kitty GPU texture upload cache whose limits can be adjusted at
/// runtime.
abstract interface class KittyTextureCacheConfigurableBackend {
  /// Updates the maximum cached Kitty texture count and VRAM byte budget,
  /// evicting oldest entries immediately when the new limits are smaller.
  ///
  /// Both [maxImages] and [maxBytes] must be strictly positive (`> 0`);
  /// implementations throw a [RangeError] otherwise.
  void updateKittyTextureCacheLimits({
    required int maxImages,
    required int maxBytes,
  });
}

/// Optional capability implemented by GPU shader backends that retain per-pane
/// render targets, static scene caches, or ping-pong framebuffers across
/// frames.
abstract interface class PaneReleasableShaderBackend {
  /// Releases GPU render targets and per-pane caches associated with [paneKey].
  ///
  /// When [fallbackOnly] is `true`, only Canvas-fallback background/foreground
  /// output rings are released while direct-render targets and static layers
  /// remain cached for the active pane.
  void releasePane(String paneKey, {bool fallbackOnly = false});
}

/// Opaque handle representing a compiled shader pipeline owned by a
/// [TerminalShaderBackend].
abstract interface class CompiledShaderHandle {
  /// Stable pass identifier associated with this compiled shader.
  String get id;

  /// Whether this compiled shader reads `iPrevFrame` and requires ping-pong
  /// frame persistence.
  bool get usesPrevFrame;

  /// Releases native GPU or WebGL resources held by this handle.
  void dispose();
}

/// Single pass execution record combining a compiled shader handle, its
/// per-frame uniforms, and an optional ping-pong buffer key.
typedef ShaderPassInvocation = ({
  CompiledShaderHandle handle,
  TerminalShaderUniforms uniforms,
  String? prevFrameKey,
});

/// Single scoped [ShaderRegion] pass executed synchronously inside a
/// [DirectTerminalShaderBackend] frame or asynchronously in canvas fallback.
final class ShaderRegionPassInvocation {
  /// Stable region identifier matching a [GpuRegionMaskSlice.regionId].
  final String regionId;

  /// Logical shader identifier (built-in preset or custom CLI slot ID).
  final String shaderId;

  /// Compiled shader handle for this region.
  final CompiledShaderHandle handle;

  /// Per-frame uniforms sized to the tight physical region bounds (`iRegionRect`,
  /// `iCellSize`, `uParams0`, `uParams1`).
  final TerminalShaderUniforms uniforms;

  /// Compositing stage relative to text glyphs.
  final ShaderRegionStage stage;

  /// Ascending stacking order among active regions.
  final int zIndex;

  /// Ping-pong persistence key (e.g. `'region:<id>'` or `'<pane>:region:<id>'`).
  final String prevFrameKey;

  /// Physical destination rectangle on the terminal pane viewport.
  final ui.Rect outputRectPhysical;

  /// Creates an immutable scoped region pass invocation.
  const ShaderRegionPassInvocation({
    required this.regionId,
    required this.shaderId,
    required this.handle,
    required this.uniforms,
    required this.stage,
    required this.zIndex,
    required this.prevFrameKey,
    required this.outputRectPhysical,
  });

  /// Converts this region pass into a standard [ShaderPassInvocation] for
  /// executing against a tight `uGlyphMask` input texture.
  ShaderPassInvocation toPassInvocation() =>
      (handle: handle, uniforms: uniforms, prevFrameKey: prevFrameKey);
}

/// Severity level of a [ShaderDiagnostic].
enum ShaderDiagnosticSeverity {
  /// Fatal validation or compilation error preventing shader execution.
  error,

  /// Non-fatal hazard or stage mismatch that may degrade or obscure rendering.
  warning,

  /// Informational hint or best-practice suggestion.
  info,
}

/// Pipeline phase that produced a [ShaderDiagnostic].
enum ShaderDiagnosticOrigin {
  /// Produced by [ShadertoyGlslShim] static validation prior to compilation.
  shim,

  /// Produced by a platform GLSL compiler (`impellerc` or WebGL2).
  compiler,

  /// Produced by [ShadertoyGlslShim.lint] static lint rules.
  linter,
}

/// Structured, span-addressable diagnostic emitted during shader validation,
/// compilation, or linting.
final class ShaderDiagnostic {
  /// Diagnostic severity (`error`, `warning`, or `info`).
  final ShaderDiagnosticSeverity severity;

  /// Pipeline stage that emitted this diagnostic.
  final ShaderDiagnosticOrigin origin;

  /// Human-readable description of the problem.
  final String message;

  /// Optional 1-based line number in user GLSL source.
  final int? line;

  /// Optional 1-based UTF-16 column on [line].
  final int? column;

  /// Highlighted span length in UTF-16 code units (`>= 1` when [column] != null).
  final int length;

  /// Optional actionable fix suggestion (for example `'// @fterm-stage: bg'`).
  final String? hint;

  /// Creates an immutable [ShaderDiagnostic].
  const ShaderDiagnostic({
    required this.severity,
    required this.origin,
    required this.message,
    this.line,
    this.column,
    this.length = 1,
    this.hint,
  });

  /// Resolves this diagnostic's [line], [column], and [length] against
  /// [sourceFile], clamping out-of-range coordinates safely.
  ///
  /// Returns `null` when [line] is `null`.
  FileSpan? toSourceSpan(SourceFile sourceFile) {
    final rawLine = line;
    if (rawLine == null) return null;
    if (sourceFile.length == 0 || sourceFile.lines <= 0) {
      return sourceFile.span(0, 0);
    }

    final lineIndex = (rawLine - 1).clamp(0, sourceFile.lines - 1);
    final lineStart = sourceFile.getOffset(lineIndex);
    final lineEnd = _lineContentEnd(sourceFile, lineIndex, lineStart);
    final rawColumn = column;
    if (rawColumn == null) {
      return sourceFile.span(lineStart, lineEnd);
    }

    final lineLen = lineEnd - lineStart;
    final colIndex = (rawColumn - 1).clamp(0, lineLen);
    final startOffset = lineStart + colIndex;
    final spanLen = length < 1 ? 1 : length;
    final endOffset = startOffset < lineEnd
        ? (startOffset + spanLen).clamp(startOffset, lineEnd)
        : startOffset;
    return sourceFile.span(startOffset, endOffset);
  }

  static int _lineContentEnd(
    SourceFile sourceFile,
    int lineIndex,
    int lineStart,
  ) {
    var end = lineIndex + 1 < sourceFile.lines
        ? sourceFile.getOffset(lineIndex + 1)
        : sourceFile.length;
    while (end > lineStart) {
      final ch = sourceFile.getText(end - 1, end);
      if (ch == '\n' || ch == '\r') {
        end--;
      } else {
        break;
      }
    }
    return end;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ShaderDiagnostic &&
          other.severity == severity &&
          other.origin == origin &&
          other.message == message &&
          other.line == line &&
          other.column == column &&
          other.length == length &&
          other.hint == hint;

  @override
  int get hashCode =>
      Object.hash(severity, origin, message, line, column, length, hint);

  @override
  String toString() {
    final loc = line == null
        ? ''
        : column == null
        ? ' ($line)'
        : ' ($line:$column)';
    return 'ShaderDiagnostic[${severity.name}/${origin.name}$loc]: $message';
  }
}

/// Structured error raised when validating, shimming, or compiling a custom
/// terminal fragment shader fails.
final class ShaderCompileException implements Exception {
  /// Identifier or path of the shader that failed compilation.
  final String shaderId;

  /// Human-readable summary of the compilation failure.
  final String message;

  /// Optional 1-based line number reported by the GLSL compiler.
  final int? lineNumber;

  /// Optional raw compiler log (e.g. `impellerc` stderr or `gl.getShaderInfoLog`).
  final String? compilerLog;

  final List<ShaderDiagnostic> _diagnostics;

  /// Structured span-annotated diagnostics associated with this failure.
  List<ShaderDiagnostic> get diagnostics => _diagnostics.isEmpty
      ? const <ShaderDiagnostic>[]
      : List<ShaderDiagnostic>.unmodifiable(_diagnostics);

  /// Creates a shader compilation exception.
  const ShaderCompileException({
    required this.shaderId,
    required this.message,
    this.lineNumber,
    this.compilerLog,
    this._diagnostics = const <ShaderDiagnostic>[],
  });

  @override
  String toString() {
    final location = lineNumber == null ? '' : ' (line $lineNumber)';
    return 'ShaderCompileException[$shaderId$location]: $message';
  }
}

/// Cross-platform contract implemented by Desktop (`flutter_gpu`), Web
/// (`OffscreenCanvas` WebGL2), and `disabled` shader backends.
abstract interface class TerminalShaderBackend {
  /// Identifies the active backend implementation.
  ShaderBackendKind get kind;

  /// Whether this backend can compile and run custom user GLSL shaders.
  bool get supportsCustomGlsl;

  /// Whether background passes without an `inputImage` can render
  /// synchronously during paint.
  bool get supportsSyncBackground;

  /// Compiles [shadertoyGlsl] into a reusable [CompiledShaderHandle].
  ///
  /// Throws [ShaderCompileException] if validation or GPU compilation fails.
  Future<CompiledShaderHandle> compile(
    String id,
    String shadertoyGlsl, {
    bool usesPrevFrame = false,
  });

  /// Recompiles [shadertoyGlsl] and swaps [handle] in place without tearing
  /// down downstream references.
  ///
  /// On compilation failure, implementations must leave the previously active
  /// shader program intact and throw [ShaderCompileException].
  Future<void> reload(CompiledShaderHandle handle, String shadertoyGlsl);

  /// Synchronous render path for background passes that do not sample
  /// `inputImage` (used on Desktop `flutter_gpu`).
  ui.Image? renderBackgroundSync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  });

  /// Single-flight async render path for `iChannel0` foreground passes and
  /// scoped region passes.
  Future<ui.Image?> renderPassesAsync({
    required List<ShaderPassInvocation> passes,
    required ui.Size physicalSize,
    ui.Image? inputImage,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  });

  /// Disposes all compiled handles, framebuffers, and GPU contexts owned by
  /// this backend.
  void dispose();
}

/// Optional additive contract implemented by [TerminalShaderBackend]s that can
/// render staged terminal atlas and Kitty quads directly inside the GPU shader
/// context, avoiding `RepaintBoundary.toImage()` and Web RGBA readbacks.
abstract interface class DirectTerminalShaderBackend
    implements TerminalShaderBackend {
  /// Whether direct instanced terminal rendering is currently available.
  ///
  /// Returns `false` if internal atlas shader compilation permanently failed or
  /// the GPU backend cannot support instanced rendering.
  bool get supportsDirectTerminalRender;

  /// Asynchronously prepares GPU resources required by [renderTerminalFrameSync].
  ///
  /// On Web, uploads uncached [atlasImage], [wallpaperImage], and [kittyImages]
  /// pixels with per-image in-flight deduplication. On Native Desktop, compiles
  /// the internal Impeller instanced atlas pipeline once. Returns `true` when
  /// resources are ready for synchronous rendering.
  Future<bool> prepareDirectResources({
    required ui.Image atlasImage,
    ui.Image? wallpaperImage,
    Iterable<ui.Image> kittyImages = const <ui.Image>[],
  });

  /// Synchronously renders [backgroundPasses] (or [wallpaperImage] cover fill),
  /// staged terminal atlas + Kitty quads from [batch], and [foregroundPasses]
  /// inside one GPU context.
  ///
  /// Returns `null` when any required texture or internal pipeline is not yet
  /// primed (or after context loss), signaling the host to trigger
  /// [prepareDirectResources] and bridge via fallback.
  ui.Image? renderTerminalFrameSync({
    required List<ShaderPassInvocation> backgroundPasses,
    required List<ShaderPassInvocation> foregroundPasses,
    required ui.Size physicalSize,
    required ui.Image atlasImage,
    required GpuAtlasQuadBatch batch,
    ui.Image? wallpaperImage,
    GpuFrameWatchdog? watchdog,
  });
}

/// Optional capability interface for [DirectTerminalShaderBackend]
/// implementations that retain the last clean background-shader texture per
/// pane so [TerminalShaderHost] can snapshot and scale it during resize bypass
/// without extra shader passes or backing texture reallocations.
abstract interface class DirectBackgroundSnapshotBackend {
  /// Detaches the last rendered background-shader texture for [paneKey] and
  /// returns it as a caller-owned [ui.Image], or `null` if no background
  /// shader output is cached for [paneKey].
  ui.Image? takeDirectBackgroundSnapshot(String paneKey);
}

/// Captured raw RGBA pixels and dimensions read from a cloned [ui.Image].
final class RgbaImagePixels {
  /// Raw RGBA pixel bytes.
  final ByteData bytes;

  /// Pixel width captured from the cloned image.
  final int width;

  /// Pixel height captured from the cloned image.
  final int height;

  /// Creates an immutable [RgbaImagePixels] snapshot.
  const RgbaImagePixels({
    required this.bytes,
    required this.width,
    required this.height,
  });
}

/// Returns whether desktop `flutter_gpu` defaults to uploading `ui.Image`
/// pixels via `Texture.overwrite` instead of wrapping with
/// `gpu.Texture.fromImage` on [platform].
///
/// Defaults to `true` on Windows and Linux. On Linux (Impeller OpenGLES),
/// Flutter 3.50's `flutter::gpu::GetTextureFromImage`
/// (`flutter/lib/gpu/texture.cc`) creates a temporary `AiksContext` and
/// `ContentContext` on the Dart UI thread and submits a command buffer whose
/// `GpuSubmissionTracker` completion is deferred into `ReactorGLES`'s
/// per-thread queue for the UI thread, which never reacts. That freezes
/// `GpuSubmissionTracker::CompletedThrough()` and causes `HostBuffer::Reset`
/// to leak a ~1 MiB buffer on every subsequent frame (see
/// https://github.com/flutter/flutter/issues/199665).
bool defaultUsePixelUploadForPlatform(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.windows || TargetPlatform.linux => true,
      TargetPlatform.android ||
      TargetPlatform.fuchsia ||
      TargetPlatform.iOS ||
      TargetPlatform.macOS => false,
    };

/// Clones [image] synchronously before awaiting `toByteData(rawRgba)` so
/// callers that dispose the original [ui.Image] mid-readback cannot trigger
/// disposed-image failures during readback or post-await dimension lookups.
///
/// Returns `null` if [image] is `null`, already disposed, or pixel readback
/// fails. Always disposes the internal clone in a `finally` block.
Future<RgbaImagePixels?> readImageRgbaSafely(ui.Image? image) async {
  if (image == null) return null;
  ui.Image? cloned;
  try {
    cloned = image.clone();
    final width = cloned.width;
    final height = cloned.height;
    final bytes = await cloned.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (bytes == null || width <= 0 || height <= 0) return null;
    return RgbaImagePixels(bytes: bytes, width: width, height: height);
  } on Object {
    return null;
  } finally {
    cloned?.dispose();
  }
}
