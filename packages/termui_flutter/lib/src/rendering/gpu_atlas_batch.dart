import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:termui/ui/buffer.dart';
import 'package:termui/ui/widgets/display/kitty_image.dart';

import 'kitty_run_helper.dart';
import 'shader_backend.dart';
import 'staging_cache.dart';

/// Maximum number of Kitty GPU textures retained per cache before LRU eviction.
const int kittyGpuCacheMaxImages = 64;

const int _kittyGpuCacheMaxFullSizeImages = 4;

/// Default per-cache VRAM byte budget across cached Kitty GPU textures
/// (`4 * 64 MiB = 256 MiB`).
const int kittyGpuCacheMaxBytes =
    KittyImageData.maxRgbaBytes * _kittyGpuCacheMaxFullSizeImages;

/// Instance slice describing the packed glyph quads belonging to one scoped
/// `ShaderRegion`'s `uGlyphMask` texture in [GpuAtlasQuadBatch.regionMaskInstanceData].
final class GpuRegionMaskSlice {
  /// Stable region identifier matching `ShaderRegion.id`.
  final String regionId;

  /// Starting instance index inside [GpuAtlasQuadBatch.regionMaskInstanceData].
  final int startInstance;

  /// Number of packed glyph instances belonging to this region mask.
  final int instanceCount;

  /// Physical destination rectangle of the region output on the terminal pane.
  final ui.Rect outputRectPhysical;

  /// Creates an immutable region mask slice descriptor.
  const GpuRegionMaskSlice({
    required this.regionId,
    required this.startInstance,
    required this.instanceCount,
    required this.outputRectPhysical,
  });
}

/// A single coalesced Kitty graphics textured quad in physical viewport pixels.
final class GpuKittyQuad {
  /// Decoded Kitty GPU image to sample, or `null` when uploading raw pixels
  /// directly (e.g. [KittyImageData.formatRgb24] unpacked on GPU).
  final ui.Image? image;

  /// Optional CPU-side raw pixel buffer matching [effectivePixelWidth] x
  /// [effectivePixelHeight] in [rawPixelFormat] (`formatRgba32` straight
  /// RGBA8888 or `formatRgb24` packed RGB888).
  ///
  /// When provided, direct GPU backends may upload pixels synchronously without
  /// reading back [image]. Callers must not mutate the buffer after creating
  /// this quad.
  final Uint8List? rawRgbaPixels;

  /// Kitty pixel format for [rawRgbaPixels] ([KittyImageData.formatRgba32] or
  /// [KittyImageData.formatRgb24]).
  final int rawPixelFormat;

  /// Explicit source pixel width when [image] is `null`.
  final int? pixelWidth;

  /// Explicit source pixel height when [image] is `null`.
  final int? pixelHeight;

  /// Optional lightweight identity key for GPU texture caches when [image] is
  /// `null`.
  ///
  /// Prefer a lightweight token (for example, an [Expando]-associated [Object]
  /// per [KittyImageData]) rather than passing the [KittyImageData] or its raw
  /// pixel buffer directly, so downstream GPU texture caches do not pin
  /// [KittyImageData.rgbaPixels] after eviction or deletion from
  /// [KittyImageRegistry].
  final Object? rawPixelCacheKey;

  /// Optional immutable key with stable value equality (`==` and `hashCode`)
  /// identifying the logical Kitty image slot (for example, a `(registry,
  /// imageId)` record).
  ///
  /// GPU texture caches use this key to evict superseded versions when a
  /// logical image slot is replaced.
  final Object? cacheSlot;

  /// Destination X origin in physical pixels.
  final double dstX;

  /// Destination Y origin in physical pixels.
  final double dstY;

  /// Destination width in physical pixels.
  final double dstWidth;

  /// Destination height in physical pixels.
  final double dstHeight;

  /// Normalized left texture coordinate in `[0, 1]`.
  final double u0;

  /// Normalized top texture coordinate in `[0, 1]`.
  final double v0;

  /// Normalized right texture coordinate in `[0, 1]`.
  final double u1;

  /// Normalized bottom texture coordinate in `[0, 1]`.
  final double v1;

  /// Source pixel width resolved from [pixelWidth] or [image].
  int get effectivePixelWidth => pixelWidth ?? image?.width ?? 0;

  /// Source pixel height resolved from [pixelHeight] or [image].
  int get effectivePixelHeight => pixelHeight ?? image?.height ?? 0;

  /// Stable identity cache key for GPU texture upload caches.
  Object get textureCacheKey => image ?? rawPixelCacheKey ?? rawRgbaPixels!;

  /// Creates an immutable Kitty textured quad descriptor.
  const GpuKittyQuad({
    this.image,
    this.rawRgbaPixels,
    this.rawPixelFormat = KittyImageData.formatRgba32,
    this.pixelWidth,
    this.pixelHeight,
    this.rawPixelCacheKey,
    this.cacheSlot,
    required this.dstX,
    required this.dstY,
    required this.dstWidth,
    required this.dstHeight,
    required this.u0,
    required this.v0,
    required this.u1,
    required this.v1,
  }) : assert(
         image != null ||
             (rawRgbaPixels != null &&
                 pixelWidth != null &&
                 pixelWidth > 0 &&
                 pixelHeight != null &&
                 pixelHeight > 0),
       ),
       assert(
         rawPixelFormat == KittyImageData.formatRgba32 ||
             rawPixelFormat == KittyImageData.formatRgb24,
         'rawPixelFormat must be KittyImageData.formatRgba32 or '
         'KittyImageData.formatRgb24',
       );
}

/// Platform-agnostic packed GPU sprite instance batch built from a staged
/// [StagingBufferSet].
///
/// Instances are packed in exact `TuiAtlasPainter` Z-order:
/// - `[0 .. italicStartInstanceIndex)`: optional default background fill,
///   background cells, foreground glyphs, and color emoji (`NEAREST`).
/// - `[italicStartInstanceIndex .. kittyInsertInstanceIndex)`: synthetic
///   skewed italic and bold-italic (`+0.6` logical px) sprites (`LINEAR`).
/// - [kittyQuads] draw between `kittyInsertInstanceIndex` and post-Kitty quads
///   (`LINEAR`).
/// - `[kittyInsertInstanceIndex .. instanceCount)`: decorations (underlines,
///   curly underlines, strikethrough, overline) and out-of-bounds dim scrims /
///   1 px borders (`NEAREST`).
///
/// Per-instance vertex layout (16 `float32` = 64 bytes, 16-byte aligned):
/// - `loc 1` (`vec4`): `dstRect` `(x, y, width, height)` in physical pixels.
/// - `loc 2` (`vec4`): `uvRect` `(u0, v0, u1, v1)` normalized in `[0, 1]`.
/// - `loc 3` (`vec4`): `color` premultiplied `(r, g, b, a)`.
/// - `loc 4` (`vec4`): `extra` `(shearSlopeX, shearOriginY, modeFlags, rotationRad)`.
final class GpuAtlasQuadBatch {
  /// Number of `float32` scalars packed per instance.
  static const int floatsPerInstance = 16;

  /// Byte stride per instance (`64` bytes).
  static const int bytesPerInstance = floatsPerInstance * 4;

  /// `modeFlags` value selecting modulated atlas texture sampling.
  static const double modeTextured = 0.0;

  /// `modeFlags` value selecting solid-color output (skips atlas sampling).
  static const double modeSolid = 1.0;

  /// Shared empty instance buffer used when dynamic transform or region-mask
  /// slices are inactive.
  static final Float32List emptyInstanceData = Float32List(0);

  /// Reusable backing buffer; active floats are `[0 .. instanceCount * 16)`.
  final Float32List instanceData;

  /// Number of active packed sprite instances in [instanceData].
  final int instanceCount;

  /// End index of background quads (`[0 .. bgEndInstanceIndex)`), allowing
  /// `underGlyphs` shader regions to composite between backgrounds and glyphs.
  final int bgEndInstanceIndex;

  /// Start index of the synthetic-italic (`LINEAR`) instance slice.
  final int italicStartInstanceIndex;

  /// Split index where [kittyQuads] are rendered before post-Kitty instances.
  final int kittyInsertInstanceIndex;

  /// Monotonic generation incremented whenever static packed instance data
  /// changes.
  ///
  /// Backends compare this token to skip `bufferSubData` / `DeviceBuffer`
  /// re-uploads on pure animation (`iTime`) or per-cell transform tween ticks.
  final int generation;

  /// Packed ARGB default terminal background color.
  final int defaultBackgroundArgb;

  /// Direct layered Kitty graphics quads with `z < -1073741824` drawn before
  /// non-default cell background quads.
  final List<GpuKittyQuad> underBgKittyQuads;

  /// Direct layered Kitty graphics quads with `-1073741824 <= z < 0` drawn at
  /// [bgEndInstanceIndex] (between cell backgrounds and text glyphs).
  final List<GpuKittyQuad> bgKittyQuads;

  /// Coalesced Kitty graphics quads (`U+10EEEE` placeholders and direct `z >= 0`
  /// placements) drawn at [kittyInsertInstanceIndex].
  final List<GpuKittyQuad> kittyQuads;

  /// Whether any of the three Kitty Z-layer quad lists is non-empty.
  bool get hasAnyKittyQuads =>
      underBgKittyQuads.isNotEmpty ||
      bgKittyQuads.isNotEmpty ||
      kittyQuads.isNotEmpty;

  /// True when the frame contains Canvas-only elements (unbaked non-Kitty
  /// fallback glyphs, `OSC 66` scaled text anchor cells, multi-cell ligature
  /// runs, or inline IME composing text) that require falling back to
  /// `TuiAtlasPainter`.
  final bool hasCanvasOnlyContent;

  /// True when at least one visible Kitty placement is waiting on an in-flight
  /// asynchronous image decode (`ui.decodeImageFromPixels` / PNG decode).
  /// Direct GPU hosts hold the previous completed output image until decoding
  /// finishes instead of rendering a 1-frame hole.
  final bool hasPendingKittyDecode;

  /// Separate `zLayer`-sorted transformed-cell instance slice uploaded
  /// independently from the static grid so 120 Hz tweens upload only moving
  /// cells while static [instanceData] stays cached on the GPU.
  final Float32List transformedInstanceData;

  /// Number of active packed instances in [transformedInstanceData].
  final int transformedInstanceCount;

  /// Number of leading instances in [transformedInstanceData] with `zLayer < 0`
  /// drawn behind static foreground glyphs.
  final int transformedUnderGlyphCount;

  /// Monotonic generation incremented whenever [transformedInstanceData] changes.
  final int transformedGeneration;

  /// Separate packed glyph instance buffer feeding tight GPU-to-GPU
  /// `uGlyphMask` textures for active `ShaderRegion` passes.
  final Float32List regionMaskInstanceData;

  /// Number of active packed instances in [regionMaskInstanceData].
  final int regionMaskInstanceCount;

  /// Monotonic generation incremented whenever [regionMaskInstanceData] changes.
  final int regionMaskGeneration;

  /// Per-region ranges inside [regionMaskInstanceData].
  final List<GpuRegionMaskSlice> regionMaskSlices;

  /// Synchronous scoped `ShaderRegion` passes (capped at `<= 8`) executed
  /// inside `DirectTerminalShaderBackend.renderTerminalFrameSync`.
  final List<ShaderRegionPassInvocation> regionPasses;

  /// Optional pane identifier isolating per-pane GPU upload, mask, and static
  /// scene layer caches across split panes sharing one backend.
  final String paneKey;

  /// Creates a packed [GpuAtlasQuadBatch].
  GpuAtlasQuadBatch({
    required this.instanceData,
    required this.instanceCount,
    this.bgEndInstanceIndex = 0,
    required this.italicStartInstanceIndex,
    required this.kittyInsertInstanceIndex,
    required this.generation,
    required this.defaultBackgroundArgb,
    this.underBgKittyQuads = const <GpuKittyQuad>[],
    this.bgKittyQuads = const <GpuKittyQuad>[],
    required this.kittyQuads,
    required this.hasCanvasOnlyContent,
    this.hasPendingKittyDecode = false,
    Float32List? transformedInstanceData,
    this.transformedInstanceCount = 0,
    this.transformedUnderGlyphCount = 0,
    this.transformedGeneration = 0,
    Float32List? regionMaskInstanceData,
    this.regionMaskInstanceCount = 0,
    this.regionMaskGeneration = 0,
    this.regionMaskSlices = const <GpuRegionMaskSlice>[],
    this.regionPasses = const <ShaderRegionPassInvocation>[],
    this.paneKey = '',
  }) : transformedInstanceData = transformedInstanceData ?? emptyInstanceData,
       regionMaskInstanceData = regionMaskInstanceData ?? emptyInstanceData;

  /// Returns a view sharing the static [instanceData] and [generation] while
  /// attaching updated dynamic transform and/or region-mask slices.
  GpuAtlasQuadBatch withDynamicSlices({
    Float32List? transformedInstanceData,
    int? transformedInstanceCount,
    int? transformedUnderGlyphCount,
    int? transformedGeneration,
    Float32List? regionMaskInstanceData,
    int? regionMaskInstanceCount,
    int? regionMaskGeneration,
    List<GpuRegionMaskSlice>? regionMaskSlices,
    List<ShaderRegionPassInvocation>? regionPasses,
    bool? hasCanvasOnlyContent,
    bool? hasPendingKittyDecode,
    String? paneKey,
  }) => GpuAtlasQuadBatch(
    instanceData: instanceData,
    instanceCount: instanceCount,
    bgEndInstanceIndex: bgEndInstanceIndex,
    italicStartInstanceIndex: italicStartInstanceIndex,
    kittyInsertInstanceIndex: kittyInsertInstanceIndex,
    generation: generation,
    defaultBackgroundArgb: defaultBackgroundArgb,
    underBgKittyQuads: underBgKittyQuads,
    bgKittyQuads: bgKittyQuads,
    kittyQuads: kittyQuads,
    hasCanvasOnlyContent: hasCanvasOnlyContent ?? this.hasCanvasOnlyContent,
    hasPendingKittyDecode: hasPendingKittyDecode ?? this.hasPendingKittyDecode,
    transformedInstanceData:
        transformedInstanceData ?? this.transformedInstanceData,
    transformedInstanceCount:
        transformedInstanceCount ?? this.transformedInstanceCount,
    transformedUnderGlyphCount:
        transformedUnderGlyphCount ?? this.transformedUnderGlyphCount,
    transformedGeneration: transformedGeneration ?? this.transformedGeneration,
    regionMaskInstanceData:
        regionMaskInstanceData ?? this.regionMaskInstanceData,
    regionMaskInstanceCount:
        regionMaskInstanceCount ?? this.regionMaskInstanceCount,
    regionMaskGeneration: regionMaskGeneration ?? this.regionMaskGeneration,
    regionMaskSlices: regionMaskSlices ?? this.regionMaskSlices,
    regionPasses: regionPasses ?? this.regionPasses,
    paneKey: paneKey ?? this.paneKey,
  );
}

/// Computes the full logical size covered by the default terminal background
/// fill, expanding to [viewportSize] when non-empty while guaranteeing coverage
/// of the cell grid at [gridOffset].
ui.Size resolveDefaultBackgroundLogicalSize({
  required ui.Size viewportSize,
  required ui.Offset gridOffset,
  required int gridCols,
  required int gridRows,
  required double cellWidth,
  required double cellHeight,
}) => ui.Size(
  viewportSize.width > 0.0
      ? math.max(viewportSize.width, gridOffset.dx + gridCols * cellWidth)
      : gridCols * cellWidth,
  viewportSize.height > 0.0
      ? math.max(viewportSize.height, gridOffset.dy + gridRows * cellHeight)
      : gridRows * cellHeight,
);

/// Resolves the logical `(activeX, activeY)` boundary where out-of-bounds PTY
/// dimming begins, or `null` when the active PTY is not clamped relative to
/// both the buffer grid and the whole-cell viewport capacity.
///
/// Comparing against `max(gridCols, viewportCols)` keeps sub-cell remainder
/// margins undimmed on unclamped local panes while preserving dimming on
/// clamped remote relay panes whose buffer matches `activePtyCols x activePtyRows`.
({double activeX, double activeY})? resolveOutOfBoundsDimBounds({
  required ui.Size viewportSize,
  required ui.Offset gridOffset,
  required int gridCols,
  required int gridRows,
  required double cellWidth,
  required double cellHeight,
  required int? activePtyCols,
  required int? activePtyRows,
}) {
  final viewportCols = cellWidth > 0.0 && viewportSize.width.isFinite
      ? ((viewportSize.width - gridOffset.dx) / cellWidth).floor()
      : gridCols;
  final viewportRows = cellHeight > 0.0 && viewportSize.height.isFinite
      ? ((viewportSize.height - gridOffset.dy) / cellHeight).floor()
      : gridRows;
  final hasHorizontalClamp =
      activePtyCols != null && activePtyCols < math.max(gridCols, viewportCols);
  final hasVerticalClamp =
      activePtyRows != null && activePtyRows < math.max(gridRows, viewportRows);
  if (!hasHorizontalClamp && !hasVerticalClamp) return null;

  final activeX = hasHorizontalClamp
      ? (gridOffset.dx + math.max(0, activePtyCols) * cellWidth).clamp(
          0.0,
          viewportSize.width,
        )
      : viewportSize.width;
  final activeY = hasVerticalClamp
      ? (gridOffset.dy + math.max(0, activePtyRows) * cellHeight).clamp(
          0.0,
          viewportSize.height,
        )
      : viewportSize.height;
  if (activeX >= viewportSize.width && activeY >= viewportSize.height) {
    return null;
  }
  return (activeX: activeX, activeY: activeY);
}

/// Reusable builder that packs a [StagingBufferSet] into a [GpuAtlasQuadBatch]
/// without per-frame `Float32List` allocations in steady state.
final class GpuAtlasBatchBuilder {
  static const double _italicTranslateXFactor = 0.14;
  static const double _italicSkewSlopeX = -0.18;
  static const double _boldItalicOffsetLogical = 0.6;
  static const int _defaultOutOfBoundsDimArgb = 0x80000000;
  static const int _lightBorderArgb = 0x33FFFFFF;
  static const int _darkBorderArgb = 0x33000000;

  Float32List _buffer = Float32List(0);
  int _capacityInstances = 0;
  int _instanceCount = 0;
  int _batchGeneration = 0;
  int _lastStagingGeneration = -1;
  int _lastConfigSignature = 0;
  int _lastInstanceCount = -1;
  int _lastKittyQuadSignature = 0;
  GpuAtlasQuadBatch? _lastBatch;

  /// Packs [staged] into a [GpuAtlasQuadBatch] scaled to physical pixels using
  /// [devicePixelRatio].
  GpuAtlasQuadBatch build({
    required StagingBufferSet staged,
    required Buffer buffer,
    required ui.Size logicalSize,
    required double devicePixelRatio,
    required double cellWidth,
    required double cellHeight,
    required double atlasPhysWidth,
    required double atlasPhysHeight,
    required double fgScaleBlock,
    required double overhangFgPhysical,
    required double overhangFgLogical,
    required int defaultBackgroundArgb,
    required int stagingGeneration,
    required Map<KittyImageData, ui.Image> kittyImages,
    required Map<(KittyImageRegistry, int), ui.Image> kittyImagesById,
    Map<KittyImageData, Uint8List> kittyDecodedRgba =
        const <KittyImageData, Uint8List>{},
    Set<KittyImageData> kittyDecodingImages = const <KittyImageData>{},
    Map<KittyImageRegistry, ui.Image> kittyFallbackImages =
        const <KittyImageRegistry, ui.Image>{},
    Map<KittyImageRegistry, Uint8List> kittyFallbackRgba =
        const <KittyImageRegistry, Uint8List>{},
    bool allowDirectRawRgb24 = false,
    Map<(KittyImageRegistry, int), KittyImageData> kittyRawRgb24ById =
        const <(KittyImageRegistry, int), KittyImageData>{},
    Map<KittyImageRegistry, KittyImageData> kittyFallbackRawRgb24 =
        const <KittyImageRegistry, KittyImageData>{},
    int? activePtyCols,
    int? activePtyRows,
    int? outOfBoundsDimArgb,
    String composingText = '',
    ui.Offset gridOffset = ui.Offset.zero,
  }) {
    final kittyRevisionHash = computeScopedKittyRevisionHash(buffer);
    final configSignature = Object.hash(
      logicalSize,
      devicePixelRatio,
      cellWidth,
      cellHeight,
      atlasPhysWidth,
      atlasPhysHeight,
      fgScaleBlock,
      overhangFgPhysical,
      defaultBackgroundArgb,
      activePtyCols,
      activePtyRows,
      outOfBoundsDimArgb,
      composingText.isNotEmpty,
      Object.hash(
        allowDirectRawRgb24,
        kittyImages.length,
        kittyImagesById.length,
        kittyDecodingImages.length,
        kittyFallbackImages.length,
        kittyRevisionHash,
      ),
      buffer.hasTextSizing,
      gridOffset,
    );

    final cached = _lastBatch;
    if (cached != null &&
        stagingGeneration == _lastStagingGeneration &&
        configSignature == _lastConfigSignature &&
        staged.fallbackCount == 0 &&
        staged.ligatureCount == 0 &&
        !buffer.hasKittyImages &&
        !cached.hasAnyKittyQuads &&
        !cached.hasPendingKittyDecode) {
      return cached;
    }

    _instanceCount = 0;
    final invAtlasW = atlasPhysWidth > 0.0 ? 1.0 / atlasPhysWidth : 0.0;
    final invAtlasH = atlasPhysHeight > 0.0 ? 1.0 / atlasPhysHeight : 0.0;
    final gridCols = buffer.width;
    final gridRows = buffer.height;
    final offsetPhysX = gridOffset.dx * devicePixelRatio;
    final offsetPhysY = gridOffset.dy * devicePixelRatio;

    final estimatedInstances =
        1 +
        staged.bgCount +
        staged.fgCount +
        staged.emojiCount +
        staged.italicCount * 2 +
        staged.decoCount +
        4;
    _ensureCapacity(estimatedInstances);

    if (gridCols > 0 && gridRows > 0 && (defaultBackgroundArgb >>> 24) != 0) {
      final bgSize = resolveDefaultBackgroundLogicalSize(
        viewportSize: logicalSize,
        gridOffset: gridOffset,
        gridCols: gridCols,
        gridRows: gridRows,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
      );
      _appendSolidQuad(
        x: 0.0,
        y: 0.0,
        w: bgSize.width * devicePixelRatio,
        h: bgSize.height * devicePixelRatio,
        argb: defaultBackgroundArgb,
      );
    }

    final contentStart = _instanceCount;
    _appendSpriteList(
      transforms: staged.bgTransforms,
      rects: staged.bgRects,
      colors: staged.bgColors,
      count: staged.bgCount,
      dpr: devicePixelRatio,
      invAtlasW: invAtlasW,
      invAtlasH: invAtlasH,
    );
    final bgEnd = _instanceCount;
    _appendSpriteList(
      transforms: staged.fgTransforms,
      rects: staged.fgRects,
      colors: staged.fgColors,
      count: staged.fgCount,
      dpr: devicePixelRatio,
      invAtlasW: invAtlasW,
      invAtlasH: invAtlasH,
    );
    _appendSpriteList(
      transforms: staged.emojiTransforms,
      rects: staged.emojiRects,
      colors: null,
      count: staged.emojiCount,
      dpr: devicePixelRatio,
      invAtlasW: invAtlasW,
      invAtlasH: invAtlasH,
    );

    final italicStart = _instanceCount;
    _appendItalicSprites(
      staged: staged,
      dpr: devicePixelRatio,
      cellWidth: cellWidth,
      atlasPhysWidth: atlasPhysWidth,
      atlasPhysHeight: atlasPhysHeight,
      invAtlasW: invAtlasW,
      invAtlasH: invAtlasH,
      fgScaleBlock: fgScaleBlock,
      overhangFgPhysical: overhangFgPhysical,
      overhangFgLogical: overhangFgLogical,
    );

    final kittyInsert = _instanceCount;
    final fallbackResult = _collectKittyQuads(
      staged: staged,
      buffer: buffer,
      dpr: devicePixelRatio,
      offsetPhysX: offsetPhysX,
      offsetPhysY: offsetPhysY,
      kittyImages: kittyImages,
      kittyImagesById: kittyImagesById,
      kittyDecodedRgba: kittyDecodedRgba,
      kittyDecodingImages: kittyDecodingImages,
      kittyFallbackImages: kittyFallbackImages,
      kittyFallbackRgba: kittyFallbackRgba,
      allowDirectRawRgb24: allowDirectRawRgb24,
      kittyRawRgb24ById: kittyRawRgb24ById,
      kittyFallbackRawRgb24: kittyFallbackRawRgb24,
    );
    final directLayers = _collectDirectLayeredKittyQuads(
      buffer: buffer,
      cellWidth: cellWidth,
      cellHeight: cellHeight,
      dpr: devicePixelRatio,
      offsetPhysX: offsetPhysX,
      offsetPhysY: offsetPhysY,
      kittyImages: kittyImages,
      kittyImagesById: kittyImagesById,
      kittyDecodedRgba: kittyDecodedRgba,
      kittyDecodingImages: kittyDecodingImages,
      kittyFallbackImages: kittyFallbackImages,
      kittyFallbackRgba: kittyFallbackRgba,
      allowDirectRawRgb24: allowDirectRawRgb24,
      kittyRawRgb24ById: kittyRawRgb24ById,
      kittyFallbackRawRgb24: kittyFallbackRawRgb24,
    );
    final fgKittyQuads = directLayers.fgQuads.isEmpty
        ? fallbackResult.kittyQuads
        : <GpuKittyQuad>[...fallbackResult.kittyQuads, ...directLayers.fgQuads];

    _appendSpriteList(
      transforms: staged.decoTransforms,
      rects: staged.decoRects,
      colors: staged.decoColors,
      count: staged.decoCount,
      dpr: devicePixelRatio,
      invAtlasW: invAtlasW,
      invAtlasH: invAtlasH,
    );
    _shiftPackedInstances(
      startInstance: contentStart,
      endInstance: _instanceCount,
      italicStart: italicStart,
      italicEnd: kittyInsert,
      offsetPhysX: offsetPhysX,
      offsetPhysY: offsetPhysY,
    );

    if (activePtyCols != null || activePtyRows != null) {
      _appendOutOfBoundsDimming(
        logicalSize: logicalSize,
        gridCols: gridCols,
        gridRows: gridRows,
        gridOffset: gridOffset,
        dpr: devicePixelRatio,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
        activePtyCols: activePtyCols,
        activePtyRows: activePtyRows,
        outOfBoundsDimArgb: outOfBoundsDimArgb,
        defaultBackgroundArgb: defaultBackgroundArgb,
      );
    }

    final hasCanvasOnly =
        fallbackResult.hasCanvasOnlyFallback ||
        staged.ligatureCount > 0 ||
        composingText.isNotEmpty;
    final kittyQuadSig = _computeKittyQuadSignature(
      directLayers.underBgQuads,
      directLayers.bgQuads,
      fgKittyQuads,
    );

    if (stagingGeneration != _lastStagingGeneration ||
        configSignature != _lastConfigSignature ||
        _instanceCount != _lastInstanceCount ||
        kittyQuadSig != _lastKittyQuadSignature ||
        staged.fallbackCount > 0) {
      _batchGeneration++;
      _lastStagingGeneration = stagingGeneration;
      _lastConfigSignature = configSignature;
      _lastInstanceCount = _instanceCount;
      _lastKittyQuadSignature = kittyQuadSig;
    }

    final hasPendingKittyDecode =
        fallbackResult.hasPendingKittyDecode ||
        directLayers.hasPendingKittyDecode;
    final batch = GpuAtlasQuadBatch(
      instanceData: _buffer,
      instanceCount: _instanceCount,
      bgEndInstanceIndex: bgEnd,
      italicStartInstanceIndex: italicStart,
      kittyInsertInstanceIndex: kittyInsert,
      generation: _batchGeneration,
      defaultBackgroundArgb: defaultBackgroundArgb,
      underBgKittyQuads: directLayers.underBgQuads,
      bgKittyQuads: directLayers.bgQuads,
      kittyQuads: fgKittyQuads,
      hasCanvasOnlyContent: hasCanvasOnly,
      hasPendingKittyDecode: hasPendingKittyDecode,
    );
    _lastBatch = batch;
    return batch;
  }

  /// Invalidates the cached [GpuAtlasQuadBatch] so the next [build] repacks
  /// and increments [GpuAtlasQuadBatch.generation].
  void invalidate() {
    _lastBatch = null;
    _lastStagingGeneration = -1;
  }

  void _ensureCapacity(int requiredInstances) {
    if (requiredInstances <= _capacityInstances) return;
    var nextCap = _capacityInstances == 0 ? 256 : _capacityInstances;
    while (nextCap < requiredInstances) {
      nextCap <<= 1;
    }
    final next = Float32List(nextCap * GpuAtlasQuadBatch.floatsPerInstance);
    if (_instanceCount > 0) {
      next.setRange(
        0,
        _instanceCount * GpuAtlasQuadBatch.floatsPerInstance,
        _buffer,
      );
    }
    _buffer = next;
    _capacityInstances = nextCap;
  }

  void _shiftPackedInstances({
    required int startInstance,
    required int endInstance,
    required int italicStart,
    required int italicEnd,
    required double offsetPhysX,
    required double offsetPhysY,
  }) {
    if ((offsetPhysX == 0.0 && offsetPhysY == 0.0) ||
        startInstance >= endInstance) {
      return;
    }
    final out = _buffer;
    for (var i = startInstance; i < endInstance; i++) {
      final base = i * GpuAtlasQuadBatch.floatsPerInstance;
      out[base] += offsetPhysX;
      out[base + 1] += offsetPhysY;
      if (i >= italicStart && i < italicEnd) {
        out[base + 13] += offsetPhysY;
      }
    }
  }

  void _appendSpriteList({
    required Float32List transforms,
    required Float32List rects,
    required Int32List? colors,
    required int count,
    required double dpr,
    required double invAtlasW,
    required double invAtlasH,
  }) {
    if (count <= 0) return;
    _ensureCapacity(_instanceCount + count);
    final out = _buffer;
    for (var i = 0; i < count; i++) {
      final base = i << 2;
      final scale = transforms[base];
      final tx = transforms[base + 2];
      final ty = transforms[base + 3];
      final l = rects[base];
      final t = rects[base + 1];
      final r = rects[base + 2];
      final b = rects[base + 3];
      final dstW = (r - l) * scale * dpr;
      final dstH = (b - t) * scale * dpr;

      final outBase = _instanceCount * GpuAtlasQuadBatch.floatsPerInstance;
      out[outBase] = tx * dpr;
      out[outBase + 1] = ty * dpr;
      out[outBase + 2] = dstW;
      out[outBase + 3] = dstH;
      out[outBase + 4] = l * invAtlasW;
      out[outBase + 5] = t * invAtlasH;
      out[outBase + 6] = r * invAtlasW;
      out[outBase + 7] = b * invAtlasH;
      if (colors == null) {
        out[outBase + 8] = 1.0;
        out[outBase + 9] = 1.0;
        out[outBase + 10] = 1.0;
        out[outBase + 11] = 1.0;
      } else {
        _writePremultipliedColor(out, outBase + 8, colors[i]);
      }
      out[outBase + 12] = 0.0;
      out[outBase + 13] = 0.0;
      out[outBase + 14] = GpuAtlasQuadBatch.modeTextured;
      out[outBase + 15] = 0.0;
      _instanceCount++;
    }
  }

  void _appendItalicSprites({
    required StagingBufferSet staged,
    required double dpr,
    required double cellWidth,
    required double atlasPhysWidth,
    required double atlasPhysHeight,
    required double invAtlasW,
    required double invAtlasH,
    required double fgScaleBlock,
    required double overhangFgPhysical,
    required double overhangFgLogical,
  }) {
    final count = staged.italicCount;
    if (count <= 0) return;
    final srcRects = staged.italicSrcRects;
    final positions = staged.italicPositions;
    final colors = staged.italicColors;
    final flags = staged.italicFlags;

    for (var i = 0; i < count; i++) {
      final rBase = i << 2;
      final l = srcRects[rBase];
      final t = srcRects[rBase + 1];
      final r = srcRects[rBase + 2];
      final b = srcRects[rBase + 3];
      final pBase = i << 1;
      final x = positions[pBase];
      final y = positions[pBase + 1];
      final isBold = (flags[i] & 1) != 0;

      final expand =
          overhangFgPhysical > 0.0 &&
          l >= overhangFgPhysical &&
          t >= overhangFgPhysical &&
          r + overhangFgPhysical <= atlasPhysWidth &&
          b + overhangFgPhysical <= atlasPhysHeight;
      final padPhys = expand ? overhangFgPhysical : 0.0;
      final srcL = l - padPhys;
      final srcT = t - padPhys;
      final srcR = r + padPhys;
      final srcB = b + padPhys;
      final padLogical = expand ? overhangFgLogical : 0.0;
      final dstW = (srcR - srcL) * fgScaleBlock * dpr;
      final dstH = (srcB - srcT) * fgScaleBlock * dpr;

      final originX = x + cellWidth * _italicTranslateXFactor;
      final originYPhys = y * dpr;
      final dstY = (y - padLogical) * dpr;
      final u0 = srcL * invAtlasW;
      final v0 = srcT * invAtlasH;
      final u1 = srcR * invAtlasW;
      final v1 = srcB * invAtlasH;
      final argb = colors[i];

      _appendItalicInstance(
        dstX: (originX - padLogical) * dpr,
        dstY: dstY,
        dstW: dstW,
        dstH: dstH,
        u0: u0,
        v0: v0,
        u1: u1,
        v1: v1,
        argb: argb,
        shearOriginYPhys: originYPhys,
      );
      if (isBold) {
        _appendItalicInstance(
          dstX: (originX + _boldItalicOffsetLogical - padLogical) * dpr,
          dstY: dstY,
          dstW: dstW,
          dstH: dstH,
          u0: u0,
          v0: v0,
          u1: u1,
          v1: v1,
          argb: argb,
          shearOriginYPhys: originYPhys,
        );
      }
    }
  }

  void _appendItalicInstance({
    required double dstX,
    required double dstY,
    required double dstW,
    required double dstH,
    required double u0,
    required double v0,
    required double u1,
    required double v1,
    required int argb,
    required double shearOriginYPhys,
  }) {
    _ensureCapacity(_instanceCount + 1);
    final out = _buffer;
    final outBase = _instanceCount * GpuAtlasQuadBatch.floatsPerInstance;
    out[outBase] = dstX;
    out[outBase + 1] = dstY;
    out[outBase + 2] = dstW;
    out[outBase + 3] = dstH;
    out[outBase + 4] = u0;
    out[outBase + 5] = v0;
    out[outBase + 6] = u1;
    out[outBase + 7] = v1;
    _writePremultipliedColor(out, outBase + 8, argb);
    out[outBase + 12] = _italicSkewSlopeX;
    out[outBase + 13] = shearOriginYPhys;
    out[outBase + 14] = GpuAtlasQuadBatch.modeTextured;
    out[outBase + 15] = 0.0;
    _instanceCount++;
  }

  static int _classifyFallbackOsc66Cell(
    Buffer buffer,
    StagingBufferSet staged,
    int index,
  ) {
    final gBase = index << 1;
    final ts = KittyTextSizing(
      buffer.getTextSizing(
        staged.fallbackGridCoords[gBase],
        staged.fallbackGridCoords[gBase + 1],
      ),
    );
    if (ts.isContinuation) return 1;
    return ts.isAnchor ? 2 : 0;
  }

  ({
    List<GpuKittyQuad> kittyQuads,
    bool hasCanvasOnlyFallback,
    bool hasPendingKittyDecode,
  })
  _collectKittyQuads({
    required StagingBufferSet staged,
    required Buffer buffer,
    required double dpr,
    required double offsetPhysX,
    required double offsetPhysY,
    required Map<KittyImageData, ui.Image> kittyImages,
    required Map<(KittyImageRegistry, int), ui.Image> kittyImagesById,
    required Map<KittyImageData, Uint8List> kittyDecodedRgba,
    required Set<KittyImageData> kittyDecodingImages,
    required Map<KittyImageRegistry, ui.Image> kittyFallbackImages,
    required Map<KittyImageRegistry, Uint8List> kittyFallbackRgba,
    required bool allowDirectRawRgb24,
    required Map<(KittyImageRegistry, int), KittyImageData> kittyRawRgb24ById,
    required Map<KittyImageRegistry, KittyImageData> kittyFallbackRawRgb24,
  }) {
    final count = staged.fallbackCount;
    if (count <= 0) {
      return (
        kittyQuads: const <GpuKittyQuad>[],
        hasCanvasOnlyFallback: false,
        hasPendingKittyDecode: false,
      );
    }

    final hasTextSizing = buffer.hasTextSizing;
    List<GpuKittyQuad>? quads;
    var hasCanvasOnly = false;
    var hasPendingDecode = false;
    var index = 0;
    while (index < count) {
      final osc66Kind = hasTextSizing
          ? _classifyFallbackOsc66Cell(buffer, staged, index)
          : 0;
      if (osc66Kind != 0) {
        if (osc66Kind == 2) hasCanvasOnly = true;
        index++;
        continue;
      }

      final char = staged.fallbackChars[index];
      final mods = staged.fallbackAttrs[index << 2];
      if (!isKittyPlaceholderCell(char, mods)) {
        hasCanvasOnly = true;
        index++;
        continue;
      }

      final step = _resolveKittyRun(
        staged: staged,
        buffer: buffer,
        index: index,
        dpr: dpr,
        offsetPhysX: offsetPhysX,
        offsetPhysY: offsetPhysY,
        kittyImages: kittyImages,
        kittyImagesById: kittyImagesById,
        kittyDecodedRgba: kittyDecodedRgba,
        kittyDecodingImages: kittyDecodingImages,
        kittyFallbackImages: kittyFallbackImages,
        kittyFallbackRgba: kittyFallbackRgba,
        allowDirectRawRgb24: allowDirectRawRgb24,
        kittyRawRgb24ById: kittyRawRgb24ById,
        kittyFallbackRawRgb24: kittyFallbackRawRgb24,
      );
      if (step.quad != null) {
        (quads ??= <GpuKittyQuad>[]).add(step.quad!);
      }
      if (step.pendingDecode) {
        hasPendingDecode = true;
      }
      index = step.nextIndex;
    }

    return (
      kittyQuads: quads ?? const <GpuKittyQuad>[],
      hasCanvasOnlyFallback: hasCanvasOnly,
      hasPendingKittyDecode: hasPendingDecode,
    );
  }

  ({
    List<GpuKittyQuad> underBgQuads,
    List<GpuKittyQuad> bgQuads,
    List<GpuKittyQuad> fgQuads,
    bool hasPendingKittyDecode,
  })
  _collectDirectLayeredKittyQuads({
    required Buffer buffer,
    required double cellWidth,
    required double cellHeight,
    required double dpr,
    required double offsetPhysX,
    required double offsetPhysY,
    required Map<KittyImageData, ui.Image> kittyImages,
    required Map<(KittyImageRegistry, int), ui.Image> kittyImagesById,
    required Map<KittyImageData, Uint8List> kittyDecodedRgba,
    required Set<KittyImageData> kittyDecodingImages,
    required Map<KittyImageRegistry, ui.Image> kittyFallbackImages,
    required Map<KittyImageRegistry, Uint8List> kittyFallbackRgba,
    required bool allowDirectRawRgb24,
    required Map<(KittyImageRegistry, int), KittyImageData> kittyRawRgb24ById,
    required Map<KittyImageRegistry, KittyImageData> kittyFallbackRawRgb24,
  }) {
    final layered = collectLayeredDirectKittyPlacements(
      buffer,
      cellWidth: cellWidth,
      cellHeight: cellHeight,
      devicePixelRatio: dpr,
    );
    if (layered.underBgPlacements.isEmpty &&
        layered.bgPlacements.isEmpty &&
        layered.fgPlacements.isEmpty) {
      return (
        underBgQuads: const <GpuKittyQuad>[],
        bgQuads: const <GpuKittyQuad>[],
        fgQuads: const <GpuKittyQuad>[],
        hasPendingKittyDecode: false,
      );
    }
    final underBg = _buildDirectLayerQuads(
      layered.underBgPlacements,
      dpr: dpr,
      offsetPhysX: offsetPhysX,
      offsetPhysY: offsetPhysY,
      kittyImages: kittyImages,
      kittyImagesById: kittyImagesById,
      kittyDecodedRgba: kittyDecodedRgba,
      kittyDecodingImages: kittyDecodingImages,
      kittyFallbackImages: kittyFallbackImages,
      kittyFallbackRgba: kittyFallbackRgba,
      allowDirectRawRgb24: allowDirectRawRgb24,
      kittyRawRgb24ById: kittyRawRgb24ById,
      kittyFallbackRawRgb24: kittyFallbackRawRgb24,
    );
    final bg = _buildDirectLayerQuads(
      layered.bgPlacements,
      dpr: dpr,
      offsetPhysX: offsetPhysX,
      offsetPhysY: offsetPhysY,
      kittyImages: kittyImages,
      kittyImagesById: kittyImagesById,
      kittyDecodedRgba: kittyDecodedRgba,
      kittyDecodingImages: kittyDecodingImages,
      kittyFallbackImages: kittyFallbackImages,
      kittyFallbackRgba: kittyFallbackRgba,
      allowDirectRawRgb24: allowDirectRawRgb24,
      kittyRawRgb24ById: kittyRawRgb24ById,
      kittyFallbackRawRgb24: kittyFallbackRawRgb24,
    );
    final fg = _buildDirectLayerQuads(
      layered.fgPlacements,
      dpr: dpr,
      offsetPhysX: offsetPhysX,
      offsetPhysY: offsetPhysY,
      kittyImages: kittyImages,
      kittyImagesById: kittyImagesById,
      kittyDecodedRgba: kittyDecodedRgba,
      kittyDecodingImages: kittyDecodingImages,
      kittyFallbackImages: kittyFallbackImages,
      kittyFallbackRgba: kittyFallbackRgba,
      allowDirectRawRgb24: allowDirectRawRgb24,
      kittyRawRgb24ById: kittyRawRgb24ById,
      kittyFallbackRawRgb24: kittyFallbackRawRgb24,
    );
    return (
      underBgQuads: underBg.quads,
      bgQuads: bg.quads,
      fgQuads: fg.quads,
      hasPendingKittyDecode:
          underBg.hasPendingKittyDecode ||
          bg.hasPendingKittyDecode ||
          fg.hasPendingKittyDecode,
    );
  }

  static ui.Image? _matchingFallbackImage(
    KittyImageRegistry registry,
    ui.Image? candidate,
    KittyImageData data,
  ) =>
      candidate != null &&
          candidate.width == data.pixelWidth &&
          candidate.height == data.pixelHeight &&
          isSingleReplacementKittyRegistry(registry)
      ? candidate
      : null;

  static Uint8List? _resolveFallbackRawRgba(
    ui.Image fallbackImage,
    Uint8List? fallbackRgba,
  ) {
    if (fallbackRgba == null) return null;
    final expectedBytes = fallbackImage.width * fallbackImage.height * 4;
    if (expectedBytes <= 0 || fallbackRgba.length < expectedBytes) return null;
    return fallbackRgba;
  }

  static Uint8List? _resolveQuadRawRgba({
    required ui.Image? exactImage,
    required ui.Image gpuImage,
    required ui.Image? transientFallback,
    required KittyImageData data,
    required Map<KittyImageData, Uint8List> kittyDecodedRgba,
    required Uint8List? fallbackRgba,
  }) {
    if (exactImage != null) {
      return _resolveRawRgbaPixels(exactImage, data, kittyDecodedRgba);
    }
    if (transientFallback != null && identical(gpuImage, transientFallback)) {
      return _resolveFallbackRawRgba(transientFallback, fallbackRgba);
    }
    return null;
  }

  static KittyImageData? _resolveDirectRawRgb24Data({
    required KittyImageData data,
    required KittyImageRegistry registry,
    required int imageId,
    required bool allowDirectRawRgb24,
    required Map<(KittyImageRegistry, int), KittyImageData> kittyRawRgb24ById,
    required Map<KittyImageRegistry, KittyImageData> kittyFallbackRawRgb24,
  }) {
    if (!allowDirectRawRgb24) return null;
    if (_isDirectRawRgb24Ready(data, true)) return data;
    if (!isPendingAsyncKittyPlaceholder(data)) return null;
    final byId = kittyRawRgb24ById[(registry, imageId)];
    if (byId != null && _isDirectRawRgb24Ready(byId, true)) return byId;
    final fallback = kittyFallbackRawRgb24[registry];
    if (fallback != null &&
        _isDirectRawRgb24Ready(fallback, true) &&
        fallback.pixelWidth == data.pixelWidth &&
        fallback.pixelHeight == data.pixelHeight &&
        isSingleReplacementKittyRegistry(registry)) {
      return fallback;
    }
    return null;
  }

  static final Expando<Object> _rawRgb24CacheTokens = Expando<Object>(
    'kittyRawRgb24CacheToken',
  );

  /// Returns a lightweight identity token weakly associated with [data] so
  /// downstream GPU texture caches do not pin [KittyImageData.rgbaPixels]
  /// after [KittyImageRegistry] evicts or deletes the image.
  static Object _rawRgb24CacheToken(KittyImageData data) =>
      _rawRgb24CacheTokens[data] ??= Object();

  static bool _isDirectRawRgb24Ready(
    KittyImageData data,
    bool allowDirectRawRgb24,
  ) =>
      allowDirectRawRgb24 &&
      data.format == KittyImageData.formatRgb24 &&
      data.pixelWidth > 0 &&
      data.pixelHeight > 0 &&
      data.rgbaPixels.length >= data.pixelWidth * data.pixelHeight * 3;

  ({List<GpuKittyQuad> quads, bool hasPendingKittyDecode})
  _buildDirectLayerQuads(
    List<ResolvedKittyDirectPlacement> placements, {
    required double dpr,
    required double offsetPhysX,
    required double offsetPhysY,
    required Map<KittyImageData, ui.Image> kittyImages,
    required Map<(KittyImageRegistry, int), ui.Image> kittyImagesById,
    required Map<KittyImageData, Uint8List> kittyDecodedRgba,
    required Set<KittyImageData> kittyDecodingImages,
    required Map<KittyImageRegistry, ui.Image> kittyFallbackImages,
    required Map<KittyImageRegistry, Uint8List> kittyFallbackRgba,
    required bool allowDirectRawRgb24,
    required Map<(KittyImageRegistry, int), KittyImageData> kittyRawRgb24ById,
    required Map<KittyImageRegistry, KittyImageData> kittyFallbackRawRgb24,
  }) {
    if (placements.isEmpty) {
      return (quads: const <GpuKittyQuad>[], hasPendingKittyDecode: false);
    }
    List<GpuKittyQuad>? quads;
    var hasPendingDecode = false;
    for (final item in placements) {
      final data = item.imageData;
      final exactImage = kittyImages[data];
      final directRgb24 = _resolveDirectRawRgb24Data(
        data: data,
        registry: item.registry,
        imageId: item.placement.imageId,
        allowDirectRawRgb24: allowDirectRawRgb24,
        kittyRawRgb24ById: kittyRawRgb24ById,
        kittyFallbackRawRgb24: kittyFallbackRawRgb24,
      );
      if (directRgb24 != null) {
        (quads ??= <GpuKittyQuad>[]).add(
          GpuKittyQuad(
            image: identical(directRgb24, data) ? exactImage : null,
            rawRgbaPixels: directRgb24.rgbaPixels,
            rawPixelFormat: KittyImageData.formatRgb24,
            pixelWidth: directRgb24.pixelWidth,
            pixelHeight: directRgb24.pixelHeight,
            rawPixelCacheKey: _rawRgb24CacheToken(directRgb24),
            cacheSlot: identical(directRgb24, data)
                ? _resolveKittySlotKey(item.registry, item.placement.imageId)
                : null,
            dstX: item.dstX * dpr + offsetPhysX,
            dstY: item.dstY * dpr + offsetPhysY,
            dstWidth: item.dstWidth * dpr,
            dstHeight: item.dstHeight * dpr,
            u0: item.u0,
            v0: item.v0,
            u1: item.u1,
            v1: item.v1,
          ),
        );
        continue;
      }
      final isDecoding =
          exactImage == null &&
          (isPendingAsyncKittyPlaceholder(data) ||
              kittyDecodingImages.contains(data));
      final transientFallback = isDecoding
          ? _matchingFallbackImage(
              item.registry,
              kittyFallbackImages[item.registry],
              data,
            )
          : null;
      final gpuImage =
          exactImage ??
          kittyImagesById[(item.registry, item.placement.imageId)] ??
          transientFallback;
      if (isDecoding && transientFallback == null) {
        hasPendingDecode = true;
      }
      if (gpuImage == null) {
        // Wait for async ui.decodeImageFromPixels / PNG decode instead of
        // dropping the whole pane into Canvas fallback for one frame.
        continue;
      }
      final rawRgba = _resolveQuadRawRgba(
        exactImage: exactImage,
        gpuImage: gpuImage,
        transientFallback: transientFallback,
        data: data,
        kittyDecodedRgba: kittyDecodedRgba,
        fallbackRgba: kittyFallbackRgba[item.registry],
      );
      (quads ??= <GpuKittyQuad>[]).add(
        GpuKittyQuad(
          image: gpuImage,
          rawRgbaPixels: rawRgba,
          cacheSlot: _resolveKittyCacheSlot(
            exactImage,
            item.registry,
            item.placement.imageId,
          ),
          dstX: item.dstX * dpr + offsetPhysX,
          dstY: item.dstY * dpr + offsetPhysY,
          dstWidth: item.dstWidth * dpr,
          dstHeight: item.dstHeight * dpr,
          u0: item.u0,
          v0: item.v0,
          u1: item.u1,
          v1: item.v1,
        ),
      );
    }
    return (
      quads: quads ?? const <GpuKittyQuad>[],
      hasPendingKittyDecode: hasPendingDecode,
    );
  }

  static int _computeKittyQuadSignature(
    List<GpuKittyQuad> underBg,
    List<GpuKittyQuad> bg,
    List<GpuKittyQuad> fg,
  ) {
    if (underBg.isEmpty && bg.isEmpty && fg.isEmpty) return 0;
    var h = Object.hash(underBg.length, bg.length, fg.length);
    h = _mixKittyQuadListSignature(h, underBg);
    h = _mixKittyQuadListSignature(h, bg);
    return _mixKittyQuadListSignature(h, fg);
  }

  static int _mixKittyQuadListSignature(int seed, List<GpuKittyQuad> quads) {
    var h = seed;
    for (final q in quads) {
      h = Object.hash(
        h,
        identityHashCode(q.textureCacheKey),
        q.dstX,
        q.dstY,
        q.dstWidth,
        q.dstHeight,
        q.u0,
        q.v0,
        q.u1,
        q.v1,
      );
    }
    return h;
  }

  ({int nextIndex, GpuKittyQuad? quad, bool pendingDecode}) _resolveKittyRun({
    required StagingBufferSet staged,
    required Buffer buffer,
    required int index,
    required double dpr,
    required double offsetPhysX,
    required double offsetPhysY,
    required Map<KittyImageData, ui.Image> kittyImages,
    required Map<(KittyImageRegistry, int), ui.Image> kittyImagesById,
    required Map<KittyImageData, Uint8List> kittyDecodedRgba,
    required Set<KittyImageData> kittyDecodingImages,
    required Map<KittyImageRegistry, ui.Image> kittyFallbackImages,
    required Map<KittyImageRegistry, Uint8List> kittyFallbackRgba,
    required bool allowDirectRawRgb24,
    required Map<(KittyImageRegistry, int), KittyImageData> kittyRawRgb24ById,
    required Map<KittyImageRegistry, KittyImageData> kittyFallbackRawRgb24,
  }) {
    final char = staged.fallbackChars[index];
    final coords = parseKittyPlaceholderCell(char);
    if (coords == null) {
      return (nextIndex: index + 1, quad: null, pendingDecode: false);
    }

    final gBase = index << 1;
    final gridCol = staged.fallbackGridCoords[gBase];
    final gridRow = staged.fallbackGridCoords[gBase + 1];
    final aBase = index << 2;
    final fgArgb = staged.fallbackAttrs[aBase + 1];
    final x = staged.fallbackRects[aBase];
    final y = staged.fallbackRects[aBase + 1];
    final w = staged.fallbackRects[aBase + 2];
    final h = staged.fallbackRects[aBase + 3];

    final imageId = extractKittyCellImageId(char, fgArgb);
    final registry = buffer.lookupKittyRegistry(gridCol, gridRow);
    final data = registry.activeImageData(imageId);
    final placementId = extractKittyCellPlacementId(
      buffer.getUnderlineColor(gridCol, gridRow),
    );
    final placement = registry.lookupPlacement(imageId, placementId);
    final gridCols = placement != null && placement.cols > 0
        ? placement.cols
        : (data?.gridCols ?? 0);
    final gridRows = placement != null && placement.rows > 0
        ? placement.rows
        : (data?.gridRows ?? 0);
    if (data == null ||
        gridCols <= 0 ||
        gridRows <= 0 ||
        coords.row >= gridRows ||
        coords.col >= gridCols) {
      return (nextIndex: index + 1, quad: null, pendingDecode: false);
    }

    final endIdx = measureKittyRunEnd(
      staged: staged,
      buffer: buffer,
      startIndex: index,
      data: data,
      imageId: imageId,
      gridRow: gridRow,
      startGridCol: gridCol,
      tileRow: coords.row,
      startTileCol: coords.col,
      maxTileCols: gridCols,
    );
    final runCols = endIdx - index;

    final exactImage = kittyImages[data];
    final directRgb24 = _resolveDirectRawRgb24Data(
      data: data,
      registry: registry,
      imageId: imageId,
      allowDirectRawRgb24: allowDirectRawRgb24,
      kittyRawRgb24ById: kittyRawRgb24ById,
      kittyFallbackRawRgb24: kittyFallbackRawRgb24,
    );
    if (directRgb24 != null) {
      final uv = resolveKittySourceUv(
        imageWidth: directRgb24.pixelWidth,
        imageHeight: directRgb24.pixelHeight,
        placement: placement,
        subU0: coords.col / gridCols,
        subV0: coords.row / gridRows,
        subU1: (coords.col + runCols) / gridCols,
        subV1: (coords.row + 1) / gridRows,
      );
      final offset = resolveKittyCellOffset(
        placement: placement,
        cellWidth: w,
        cellHeight: h,
        devicePixelRatio: dpr,
      );
      return (
        nextIndex: endIdx,
        quad: GpuKittyQuad(
          image: identical(directRgb24, data) ? exactImage : null,
          rawRgbaPixels: directRgb24.rgbaPixels,
          rawPixelFormat: KittyImageData.formatRgb24,
          pixelWidth: directRgb24.pixelWidth,
          pixelHeight: directRgb24.pixelHeight,
          rawPixelCacheKey: _rawRgb24CacheToken(directRgb24),
          cacheSlot: identical(directRgb24, data)
              ? _resolveKittySlotKey(registry, imageId)
              : null,
          dstX: (x + offset.dx) * dpr + offsetPhysX,
          dstY: (y + offset.dy) * dpr + offsetPhysY,
          dstWidth: (runCols * w + kittyTileOverlapLogical) * dpr,
          dstHeight: (h + kittyTileOverlapLogical) * dpr,
          u0: uv.u0,
          v0: uv.v0,
          u1: uv.u1,
          v1: uv.v1,
        ),
        pendingDecode: false,
      );
    }
    final isDecoding =
        exactImage == null &&
        (isPendingAsyncKittyPlaceholder(data) ||
            kittyDecodingImages.contains(data));
    final transientFallback = isDecoding
        ? _matchingFallbackImage(registry, kittyFallbackImages[registry], data)
        : null;
    final pendingDecode = isDecoding && transientFallback == null;
    final gpuImage =
        exactImage ?? kittyImagesById[(registry, imageId)] ?? transientFallback;
    if (gpuImage == null) {
      // Wait for async image decode instead of triggering a Canvas fallback
      // storm while ui.decodeImageFromPixels is in flight.
      return (nextIndex: endIdx, quad: null, pendingDecode: pendingDecode);
    }

    final uv = resolveKittySourceUv(
      imageWidth: data.pixelWidth,
      imageHeight: data.pixelHeight,
      placement: placement,
      subU0: coords.col / gridCols,
      subV0: coords.row / gridRows,
      subU1: (coords.col + runCols) / gridCols,
      subV1: (coords.row + 1) / gridRows,
    );
    final offset = resolveKittyCellOffset(
      placement: placement,
      cellWidth: w,
      cellHeight: h,
      devicePixelRatio: dpr,
    );

    final rawRgba = _resolveQuadRawRgba(
      exactImage: exactImage,
      gpuImage: gpuImage,
      transientFallback: transientFallback,
      data: data,
      kittyDecodedRgba: kittyDecodedRgba,
      fallbackRgba: kittyFallbackRgba[registry],
    );
    return (
      nextIndex: endIdx,
      quad: GpuKittyQuad(
        image: gpuImage,
        rawRgbaPixels: rawRgba,
        cacheSlot: _resolveKittyCacheSlot(exactImage, registry, imageId),
        dstX: (x + offset.dx) * dpr + offsetPhysX,
        dstY: (y + offset.dy) * dpr + offsetPhysY,
        dstWidth: (runCols * w + kittyTileOverlapLogical) * dpr,
        dstHeight: (h + kittyTileOverlapLogical) * dpr,
        u0: uv.u0,
        v0: uv.v0,
        u1: uv.u1,
        v1: uv.v1,
      ),
      pendingDecode: pendingDecode,
    );
  }

  static Object _resolveKittySlotKey(KittyImageRegistry registry, int imageId) {
    final anim = registry.lookupAnimation(imageId);
    if (anim != null) {
      return (registry, imageId, anim.currentFrameNumber);
    }
    return (registry, imageId);
  }

  static Object? _resolveKittyCacheSlot(
    ui.Image? exactImage,
    KittyImageRegistry registry,
    int imageId,
  ) => exactImage == null ? null : _resolveKittySlotKey(registry, imageId);

  static Uint8List? _resolveRawRgbaPixels(
    ui.Image? exactImage,
    KittyImageData data,
    Map<KittyImageData, Uint8List> kittyDecodedRgba,
  ) {
    if (exactImage == null) return null;
    if (exactImage.width != data.pixelWidth ||
        exactImage.height != data.pixelHeight) {
      return null;
    }
    final raw = switch (data.format) {
      KittyImageData.formatRgba32 => data.rgbaPixels,
      KittyImageData.formatRgb24 ||
      KittyImageData.formatPng => kittyDecodedRgba[data],
      _ => null,
    };
    if (raw == null) return null;
    final expectedBytes = data.pixelWidth * data.pixelHeight * 4;
    if (expectedBytes <= 0 || raw.length < expectedBytes) {
      return null;
    }
    return raw;
  }

  void _appendOutOfBoundsDimming({
    required ui.Size logicalSize,
    required int gridCols,
    required int gridRows,
    required ui.Offset gridOffset,
    required double dpr,
    required double cellWidth,
    required double cellHeight,
    required int? activePtyCols,
    required int? activePtyRows,
    required int? outOfBoundsDimArgb,
    required int defaultBackgroundArgb,
  }) {
    final bounds = resolveOutOfBoundsDimBounds(
      viewportSize: logicalSize,
      gridOffset: gridOffset,
      gridCols: gridCols,
      gridRows: gridRows,
      cellWidth: cellWidth,
      cellHeight: cellHeight,
      activePtyCols: activePtyCols,
      activePtyRows: activePtyRows,
    );
    if (bounds == null) return;
    final (:activeX, :activeY) = bounds;

    final dimArgb = outOfBoundsDimArgb ?? _defaultOutOfBoundsDimArgb;
    if (activeX < logicalSize.width && activeY > 0.0) {
      _appendSolidQuad(
        x: activeX * dpr,
        y: 0.0,
        w: (logicalSize.width - activeX) * dpr,
        h: activeY * dpr,
        argb: dimArgb,
      );
    }
    if (activeY < logicalSize.height) {
      _appendSolidQuad(
        x: 0.0,
        y: activeY * dpr,
        w: logicalSize.width * dpr,
        h: (logicalSize.height - activeY) * dpr,
        argb: dimArgb,
      );
    }

    final borderArgb = _isDarkArgb(defaultBackgroundArgb)
        ? _lightBorderArgb
        : _darkBorderArgb;
    if (activeX < logicalSize.width && activeY > 0.0) {
      final bx = math.min(logicalSize.width - 0.5, activeX + 0.5);
      final bottom = activeY < logicalSize.height
          ? math.min(logicalSize.height, activeY + 1.0)
          : logicalSize.height;
      _appendSolidQuad(
        x: (bx - 0.5) * dpr,
        y: 0.0,
        w: dpr,
        h: bottom * dpr,
        argb: borderArgb,
      );
    }
    if (activeY < logicalSize.height && activeX > 0.0) {
      final by = math.min(logicalSize.height - 0.5, activeY + 0.5);
      _appendSolidQuad(
        x: 0.0,
        y: (by - 0.5) * dpr,
        w: activeX * dpr,
        h: dpr,
        argb: borderArgb,
      );
    }
  }

  void _appendSolidQuad({
    required double x,
    required double y,
    required double w,
    required double h,
    required int argb,
  }) {
    if (w <= 0.0 || h <= 0.0) return;
    _ensureCapacity(_instanceCount + 1);
    final out = _buffer;
    final outBase = _instanceCount * GpuAtlasQuadBatch.floatsPerInstance;
    out[outBase] = x;
    out[outBase + 1] = y;
    out[outBase + 2] = w;
    out[outBase + 3] = h;
    out[outBase + 4] = 0.0;
    out[outBase + 5] = 0.0;
    out[outBase + 6] = 0.0;
    out[outBase + 7] = 0.0;
    _writePremultipliedColor(out, outBase + 8, argb);
    out[outBase + 12] = 0.0;
    out[outBase + 13] = 0.0;
    out[outBase + 14] = GpuAtlasQuadBatch.modeSolid;
    out[outBase + 15] = 0.0;
    _instanceCount++;
  }

  @pragma('vm:prefer-inline')
  static void _writePremultipliedColor(Float32List out, int offset, int argb) {
    final a = ((argb >>> 24) & 0xFF) / 255.0;
    out[offset] = (((argb >>> 16) & 0xFF) / 255.0) * a;
    out[offset + 1] = (((argb >>> 8) & 0xFF) / 255.0) * a;
    out[offset + 2] = ((argb & 0xFF) / 255.0) * a;
    out[offset + 3] = a;
  }

  static bool _isDarkArgb(int argb) {
    final r = (argb >>> 16) & 0xFF;
    final g = (argb >>> 8) & 0xFF;
    final b = argb & 0xFF;
    return (0.299 * r + 0.587 * g + 0.114 * b) < 128.0;
  }
}
