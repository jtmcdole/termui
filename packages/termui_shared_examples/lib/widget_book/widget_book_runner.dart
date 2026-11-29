import "package:termui/perf/fs_locator.dart";
import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:termui/terminal/terminal.dart' as term;
import 'package:termui/termui.dart';
import 'package:termui_shared_examples/widget_book/widget_book_examples.dart';
import 'package:termui_recorder/termui_recorder.dart';
import 'package:core_bus/core_bus.dart';

/// Pre-defined pages for the shared widget book.
enum DemoPage {
  /// Single and multi-line text input fields.
  textInputs('Text Inputs'),

  /// Labels, lists, and formatted data tables.
  dataDisplays('Data Displays'),

  /// Progress bars and loading spinners.
  indicators('Indicators'),

  /// Interactive styled text and time trackers.
  richTextTimer('Rich Text & Timer'),

  /// Layout nesting and padding constraints.
  layoutPadding('Layout & Padding'),

  /// Interactive state rendering and variables.
  layoutState('Layout & State'),

  /// Available color palette swatch blocks.
  charmColors('Charm Colors'),

  /// Form inputs with navigation and validation.
  forms('Forms & Validation'),

  /// Multi-stage burger ordering form wizard.
  burgerOrder('Burger Order Form'),

  /// Expandable/collapsible file tree browser.
  fileTree('File Tree'),

  /// Bounded vertical/horizontal split pane views.
  splitPane('Split Pane'),

  /// Viewport-clamped virtual list scrolling.
  lazyScrolling('Virtual Scrolling'),

  /// Floating overlay modal dialogues and scrollbars.
  modalDialog('Modal & Scrollbar'),

  /// Sub-pixel rendering and trigonometric shape transforms.
  vectorGraphics('Clock & Radar'),

  /// Decorated boxes and list selectors.
  decoratedWidgets('Decorated Box & Selectors'),

  /// Animated progress bar transitions.
  animations('Animations & Effects'),

  /// Dynamic cursor styling protocol tests.
  mouseCursors('Mouse Cursors (OSC 22)'),

  /// 3D rotating isometric logo drawn via braille canvas.
  mcdoleLogo('3D Isometric Logo'),

  /// Btop-style network traffic sparklines.
  sparklines('Sparklines'),

  /// Match-3 emoji puzzle drop game.
  fruitGame('Fruit Drop Game'),

  /// Kitty Graphics (U+10EEEE Placeholders), cell occlusion, and KTTY inspector.
  kittyProtocol('Kitty Protocol (KTTY)'),

  /// Interactive GPU Shader Text Arcade (One Ring, Vortext, Frost, Neon/Glitch, Forge/Ripple).
  shaderArcade('Shader Text Arcade'),

  /// Unicode U+200B (ZWSP) and U+00AD (SHY) text wrapping visual showcase.
  textWrapping('Text Wrapping (ZWSP/SHY)');

  /// Display title of the demo page.
  final String title;

  /// Creates a [DemoPage].
  const DemoPage(this.title);
}

/// The shared entrypoint that coordinates terminal/platform events and drives frames.
Future<void> runWidgetBookShared(
  term.Terminal terminal,
  WidgetBookPlatform platform, {
  bool isInline = false,
}) async {
  await Tracer.initialize();

  if (!isInline) {
    terminal.enterAlternateScreen();
    terminal.hideCursor();
    terminal.enableMouseTracking();
  }

  final appKey = GlobalKey<_WidgetBookAppState>();

  final sceneManager = SceneManager(
    terminal,
    renderingMode: isInline
        ? RenderingMode.inline
        : RenderingMode.alternateScreen,
  )..enableMouseTracking = true;

  final runner = PromptRunner<void>(
    terminal: terminal,
    widget: WidgetBookApp(
      key: appKey,
      terminal: terminal,
      platform: platform,
      isInline: isInline,
    ),
    alternateScreen: !isInline,
    mode: ExecutionMode.managed,
    exitConditions: const {PromptExitTrigger.controlC: PromptExitAction.abort},
    onFramePainted: (buf) => _onWidgetBookFramePainted(
      buf,
      appKey: appKey,
      platform: platform,
      sceneManager: sceneManager,
    ),
    onKeyEvent: (event) => _handleWidgetBookGlobalKey(event, sceneManager),
  );

  final mainLayer = SceneLayer(
    renderer: runner,
    sizing: LayerSizing.fullscreen,
    x: 0,
    y: 0,
    zIndex: 0,
  );

  sceneManager.layers.add(mainLayer);
  sceneManager.focusedLayer = mainLayer;

  final eventsSub = terminal.events.listen(
    null,
    onDone: () {
      runner.abort();
    },
  );

  try {
    await runner.run();
  } on PromptAbortedException catch (e) {
    if (e.trigger != PromptExitTrigger.controlC) {
      rethrow;
    }
  } finally {
    await eventsSub.cancel();
    sceneManager.dispose();
    if (!isInline) {
      terminal.showCursor();
      terminal.disableMouseTracking();
      terminal.exitAlternateScreen();
      terminal.resetStyle();
    }
    platform.onExit();
  }
}

void _onWidgetBookFramePainted(
  Buffer buf, {
  required GlobalKey<_WidgetBookAppState> appKey,
  required WidgetBookPlatform platform,
  required SceneManager sceneManager,
}) {
  final state = appKey.currentState;
  if (state != null) {
    final activeExample = state.examples[state._selectedPage]!;
    if (activeExample.hasActiveOverlay) {
      activeExample.renderOverlay(buf, buf.width, buf.height);
    }
  }
  platform.onFrameRedrawn(buf);
  state?.recordFrame(buf);
  sceneManager.render();
}

bool _handleWidgetBookGlobalKey(KeyEvent event, SceneManager sceneManager) {
  if (event.type == KeyType.f12 || event.key == 'f12') {
    debugPaintHoverEnabled = !debugPaintHoverEnabled;
    return true;
  }
  if (!event.modifiers.contains(term.Modifier.control)) {
    return false;
  }
  if (event.key == 'p' || event.key == 'P') {
    debugMouseCursorEnabled = !debugMouseCursorEnabled;
    sceneManager.render();
    return true;
  }
  if (event.key == 'o' || event.key == 'O') {
    debugPaintHoverEnabled = !debugPaintHoverEnabled;
    return true;
  }
  return false;
}

/// The main widget for the Widget Book application.
final class WidgetBookApp extends StatefulWidget {
  /// The terminal instance.
  final term.Terminal terminal;

  /// The active widget book platform controls.
  final WidgetBookPlatform platform;

  /// Whether the widget book is rendered inline.
  final bool isInline;

  /// Creates a [WidgetBookApp] widget.
  const WidgetBookApp({
    super.key,
    required this.terminal,
    required this.platform,
    required this.isInline,
  });

  @override
  State<WidgetBookApp> createState() => _WidgetBookAppState();
}

final class _WidgetBookAppState extends State<WidgetBookApp>
    implements MouseEventHandler {
  late final FocusScopeNode _rootScopeNode = FocusScopeNode(id: 'root_scope');
  late final FocusNode _sidebarFocusNode = FocusNode(id: 'sidebar');
  FocusScopeNode _previewFocusNode = FocusScopeNode(id: 'preview');
  final _previewPaneKey = GlobalKey();
  bool _tickerRunning = false;

  DemoPage _selectedPage = DemoPage.textInputs;
  int _selectedPageIdx = 0;
  int? _hoveredPageIdx;
  bool _focusDemoPane = false;
  bool _showHelpDialog = false;
  String _statusMessage = '';

  AsciicastRecorder? castRecorder;
  bool _isRecordingCast = false;
  String? _traceFilePath;

  Timer? _statusClearTimer;
  double _currentFps = 0.0;
  int fpsFrameCount = 0;
  int lastFpsMs = 0;

  final Map<DemoPage, WidgetBookExample> examples = {
    DemoPage.textInputs: TextInputsExample(),
    DemoPage.dataDisplays: DataDisplaysExample(),
    DemoPage.indicators: IndicatorsExample(),
    DemoPage.richTextTimer: RichTextTimerExample(),
    DemoPage.layoutPadding: LayoutPaddingExample(),
    DemoPage.layoutState: LayoutStateExample(),
    DemoPage.charmColors: CharmColorsExample(),
    DemoPage.forms: FormsExample(),
    DemoPage.burgerOrder: BurgerOrderExample(),
    DemoPage.fileTree: FileTreeExample(),
    DemoPage.splitPane: SplitPaneExample(),
    DemoPage.lazyScrolling: LazyScrollingExample(),
    DemoPage.modalDialog: ModalDialogExample(),
    DemoPage.vectorGraphics: VectorGraphicsExample(),
    DemoPage.decoratedWidgets: DecoratedWidgetsExample(),
    DemoPage.animations: AnimationsExample(),
    DemoPage.mouseCursors: MouseCursorsExample(),
    DemoPage.mcdoleLogo: McdoleLogoExample(),
    DemoPage.sparklines: SparklinesExample(),
    DemoPage.fruitGame: FruitGameExample(),
    DemoPage.kittyProtocol: KittyProtocolExample(),
    DemoPage.shaderArcade: ShaderTextArcadeExample(),
    DemoPage.textWrapping: TextWrappingExample(),
  };

  StreamSubscription<String>? _pageSelectedSub;
  StreamSubscription<term.InputEvent>? _terminalEventsSub;
  bool _gpuShadersSupported = false;

  /// Updates whether the host terminal confirmed GPU shader support.
  void setGpuShadersSupported(bool supported) {
    if (_gpuShadersSupported == supported) return;
    _gpuShadersSupported = supported;
    if (examples[DemoPage.shaderArcade]
        case final ShaderTextArcadeExample arcade) {
      arcade.setGpuShadersSupported(supported);
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _initShaderCapabilities() {
    _terminalEventsSub = widget.terminal.events.listen((event) {
      if (event is term.ShaderCapabilitiesEvent) {
        setGpuShadersSupported(event.isAnySupported);
      }
    });
    widget.terminal.backend.write(ShaderApcEncoder.encodeQuery());
  }

  @override
  void initState() {
    super.initState();

    final initPage = widget.platform.initialPage;
    if (initPage != null) {
      final page = DemoPage.values.firstWhere(
        (p) => p.name == initPage,
        orElse: () => DemoPage.textInputs,
      );
      _selectedPage = page;
      _selectedPageIdx = DemoPage.values.indexOf(page);
    }

    _pageSelectedSub = pageSelectedEvent.on(widgetBookEventBus).listen((
      pageName,
    ) {
      final page = DemoPage.values.firstWhere(
        (p) => p.name == pageName,
        orElse: () => DemoPage.textInputs,
      );
      final idx = DemoPage.values.indexOf(page);
      if (idx != _selectedPageIdx) {
        _selectPage(idx);
      }
    });

    for (final example in examples.values) {
      example.attachTerminal(widget.terminal);
      example.init();
    }
    if (examples[DemoPage.kittyProtocol] case final KittyProtocolExample ktty) {
      ktty.enableKittyPassthrough = !widget.platform.shouldRenderToTerminal;
    }
    _initShaderCapabilities();

    _rootScopeNode.addChild(_sidebarFocusNode);
    _rootScopeNode.addChild(_previewFocusNode);

    _updateTickerState();
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;

    var needsRepaint = false;
    final activeExample = examples[_selectedPage];
    if (activeExample != null) {
      needsRepaint = activeExample.tick(elapsed);
    }

    fpsFrameCount++;
    final currentMs = clock.now().millisecondsSinceEpoch;
    if (lastFpsMs == 0) {
      lastFpsMs = currentMs;
    } else if (currentMs - lastFpsMs >= 500) {
      setState(() {
        _currentFps = fpsFrameCount * 1000 / (currentMs - lastFpsMs);
      });
      fpsFrameCount = 0;
      lastFpsMs = currentMs;
    } else {
      if (needsRepaint) {
        final previewElement = _previewPaneKey.currentContext as Element?;
        if (previewElement != null) {
          previewElement.markNeedsBuild();
        }
      }
    }
  }

  void _selectPage(int idx) {
    if (!mounted) return;
    final page = DemoPage.values[idx];
    if (idx != _selectedPageIdx) {
      final oldPreviewNode = _previewFocusNode;
      if (oldPreviewNode.hasFocus) {
        _sidebarFocusNode.requestFocus();
      }
      _previewFocusNode = FocusScopeNode(id: 'preview');
      oldPreviewNode.dispose();
      _rootScopeNode.addChild(_previewFocusNode);
    }
    setState(() {
      _selectedPageIdx = idx;
      _selectedPage = page;
      _hoveredPageIdx = null;
      _focusDemoPane = false;
      widget.terminal.resetMousePointer();
    });
    _updateTickerState();
    pageChangedEvent.post(widgetBookEventBus, page.name);
  }

  void _updateTickerState() {
    final activeExample = examples[_selectedPage];
    final needsTick = activeExample != null && activeExample.requiresTick;

    if (needsTick && !_tickerRunning) {
      _tickerRunning = true;
      fpsFrameCount = 0;
      lastFpsMs = 0;
      widget.platform.startTicker(_onTick);
    } else if (!needsTick && _tickerRunning) {
      _tickerRunning = false;
      widget.platform.stopTicker();
    }
  }

  @override
  void dispose() {
    _pageSelectedSub?.cancel();
    _terminalEventsSub?.cancel();
    if (_tickerRunning) {
      widget.platform.stopTicker();
    }
    _statusClearTimer?.cancel();
    _sidebarFocusNode.dispose();
    _previewFocusNode.dispose();
    _rootScopeNode.dispose();

    if (_isRecordingCast && castRecorder != null) {
      castRecorder!.close();
    }

    super.dispose();
  }

  void _setStatus(String msg) {
    if (!mounted) return;
    setState(() {
      _statusMessage = msg;
    });
    _statusClearTimer?.cancel();
    _statusClearTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() {
          _statusMessage = '';
        });
      }
    });
  }

  void _toggleRecording() {
    if (_isRecordingCast) {
      _isRecordingCast = false;
      if (castRecorder != null) {
        castRecorder!.close();
        _setStatus('Asciicast saved to recording.cast.gz');
        castRecorder = null;
      }
    } else {
      _isRecordingCast = true;
      final element = context as Element;
      final w = element.size.width;
      final h = element.size.height;
      final fs = getDefaultFileSystem();
      final timestamp = clock.now().millisecondsSinceEpoch;
      final path = fs.path.join(
        fs.currentDirectory.path,
        'recording_$timestamp.cast.gz',
      );
      final file = fs.file(path);
      castRecorder = AsciicastRecorder(
        FileAsciicastWriter(file),
        width: w,
        height: h,
      );
      _setStatus('Recording asciicast...');
    }
  }

  void recordFrame(Buffer buffer) {
    if (_isRecordingCast && castRecorder != null) {
      castRecorder!.recordFrame(buffer);
    }
  }

  Future<void> _toggleTracing() async {
    if (Tracer.isEnabled) {
      final path = _traceFilePath;
      await Tracer.stop();
      _setStatus('Tracing stopped');
      if (path != null) {
        final fs = getDefaultFileSystem();
        final file = fs.file(path);
        if (file.existsSync()) {
          final bytes = file.readAsBytesSync();
          await widget.platform.saveFile(fs.path.basename(path), bytes);
        }
      }
      _traceFilePath = null;
    } else {
      final fs = getDefaultFileSystem();
      final timestamp = clock.now().millisecondsSinceEpoch;
      final tracePath = fs.path.join(
        fs.currentDirectory.path,
        'trace_$timestamp.json.gz',
      );
      _traceFilePath = tracePath;
      await Tracer.start(tracePath, fs: fs);
      _setStatus('Tracing started: $tracePath');
    }
  }

  @override
  void handleMouseEvent(term.MouseEvent event, int localX, int localY) {
    if (_hoveredPageIdx != null) {
      setState(() {
        _hoveredPageIdx = null;
      });
    }
    final activeExample = examples[_selectedPage]!;
    final element = context as Element;
    final w = element.size.width;
    final h = element.size.height;
    if (activeExample.hasActiveOverlay) {
      activeExample.handleOverlayMouseEvent(event, localX, localY, w, h);
      return;
    }

    if (localY == 0) {
      final headerText = _getHeaderText(w, h);
      final iconStr = _isRecordingCast ? '🔴' : '⏺';
      final castBtnX = headerText.indexOf(iconStr) - 1;
      if (castBtnX >= 0 && localX >= castBtnX && localX < castBtnX + 16) {
        if (event.type == term.MouseEventType.press) {
          _toggleRecording();
        }
      }
    }
  }

  String _getHeaderText(int width, int height) {
    final prefix = widget.isInline
        ? ' 📖 Widget Book Demo (Inline) [Size: ${width}x$height] [FPS: ${_currentFps.toStringAsFixed(1)}]'
        : ' 📖 Widget Book Demo (Alt) [Size: ${width}x$height] [FPS: ${_currentFps.toStringAsFixed(1)}]';

    final castBtnText = _isRecordingCast ? '🔴 [Stop Cast]' : '⏺ [Record Cast]';
    final status = _statusMessage.isNotEmpty ? '  [$_statusMessage]' : '';

    return '$prefix  $castBtnText$status';
  }

  Map<String, String> _buildFooterBindings(WidgetBookExample activeExample) {
    final traceLabel = Tracer.isEnabled ? 'Stop Tracing' : 'Start Tracing';
    if (!_focusDemoPane) {
      return {
        'Tab': 'Focus Preview',
        'Up/Down': 'Navigate',
        'T': traceLabel,
        'H/?': 'Shortcuts Help',
        'Q': 'Quit',
      };
    }
    return {
      ...activeExample.helpBindings,
      if (!activeExample.helpBindings.keys.any((k) => k.contains('Tab')))
        'Tab': 'Sidebar',
      'Esc': 'Defocus',
      'T': traceLabel,
      if (_selectedPage != DemoPage.textInputs) 'H/?': 'Shortcuts Help',
      'Q': 'Quit',
    };
  }

  bool _handleRootKeyEvent(BuildContext context, KeyEvent event) {
    if (event.type == KeyType.tab) {
      if (event.modifiers.contains(term.Modifier.shift)) {
        _rootScopeNode.previousFocus();
      } else {
        _rootScopeNode.nextFocus();
      }
      return true;
    }

    if ((event.type == KeyType.escape || event.key == 'escape') &&
        _previewFocusNode.hasFocus) {
      _sidebarFocusNode.requestFocus();
      return true;
    }

    if (event.type != KeyType.character) {
      return false;
    }

    switch (event.key) {
      case 'q':
        PromptScope.of(context)?.done();
        return true;
      case 'h' || '?':
        if (mounted) {
          setState(() {
            _showHelpDialog = true;
          });
        }
        return true;
      case 't':
        _toggleTracing();
        return true;
      default:
        return false;
    }
  }

  Widget _buildHelpDialogOverlay() {
    void closeDialog() {
      if (mounted) {
        setState(() {
          _showHelpDialog = false;
        });
      }
    }

    return Positioned(
      left: 0,
      top: 0,
      right: 0,
      bottom: 0,
      child: ModalDismissBarrier(
        onDismiss: closeDialog,
        child: Stack([
          Positioned.center(
            width: 62,
            height: 16,
            child: Focus(
              autofocus: true,
              onKeyEvent: (event) {
                closeDialog();
                return true;
              },
              child: const HelpDialog(),
            ),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final element = context as Element;
    final width = element.size.width;
    final height = element.size.height;
    final activeExample = examples[_selectedPage]!;

    final sidebarWidth = (width * 0.25).round();
    final contentWidth = width - sidebarWidth - 3;
    final contentHeight = height - 5;

    final headerText = _getHeaderText(width, height);

    final mainLayout = Column([
      SizedBox(
        height: 1,
        child: Text(
          headerText,
          style: const Style(
            foreground: CharmColors.pepper,
            background: CharmColors.soda,
            modifiers: Modifier.bold,
          ),
        ),
      ),
      Expanded(
        child: Row([
          Flexible(
            flex: 25,
            child: Column([
              SizedBox(
                height: 1,
                child: Text(
                  ' COMPONENTS ',
                  style: Style(
                    foreground: CharmColors.soda,
                    modifiers: _focusDemoPane ? Modifier.dim : Modifier.bold,
                  ),
                ),
              ),
              Expanded(
                child: SidebarWidget(
                  items: [for (final p in DemoPage.values) p.title],
                  selectedIndex: _selectedPageIdx,
                  hoveredIndex: _hoveredPageIdx,
                  focusNode: _sidebarFocusNode,
                  onSelected: _selectPage,
                  onHovered: (idx) {
                    if (mounted) {
                      setState(() {
                        _hoveredPageIdx = idx;
                      });
                    }
                  },
                ),
              ),
            ]),
          ),
          SizedBox(
            width: 1,
            child: Grid(
              List.generate(
                max(0, height - 3),
                (_) => [GridCell('│', const Style(modifiers: Modifier.dim))],
              ),
            ),
          ),
          Expanded(
            flex: 74,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: Column([
                SizedBox(
                  height: 1,
                  child: Text(
                    '${_selectedPage.title} Preview ${_focusDemoPane ? "[ACTIVE]" : ""} ${Tracer.isEnabled ? "🔴 [TRACING]" : ""}',
                    style: const Style(
                      foreground: CharmColors.charple,
                      modifiers: Modifier.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 1, child: Text('')),
                Expanded(
                  child: PreviewPaneWidget(
                    key: _previewPaneKey,
                    activeExample: activeExample,
                    focusNode: _previewFocusNode,
                    onFocusChange: (hasFocus) {
                      if (mounted) {
                        setState(() {
                          _focusDemoPane = hasFocus;
                        });
                      }
                    },
                    contentWidth: contentWidth,
                    contentHeight: contentHeight,
                  ),
                ),
              ]),
            ),
          ),
        ]),
      ),
      SizedBox(
        height: 1,
        child: Help(
          bindings: _buildFooterBindings(activeExample),
          keyStyle: const Style(
            foreground: CharmColors.julep,
            modifiers: Modifier.bold,
          ),
        ),
      ),
    ]);

    return FocusScope(
      focusNode: _rootScopeNode,
      autofocus: true,
      onKeyEvent: (event) => _handleRootKeyEvent(context, event),
      child: Stack([
        Positioned(left: 0, top: 0, right: 0, bottom: 0, child: mainLayout),
        if (_showHelpDialog) _buildHelpDialogOverlay(),
      ]),
    );
  }
}

/// A widget representing the sidebar containing all selectable example pages.
final class SidebarWidget extends StatefulWidget {
  /// The list of items to display.
  final List<String> items;

  /// The currently selected item index.
  final int selectedIndex;

  /// The currently hovered item index, if any.
  final int? hoveredIndex;

  /// Callback when a sidebar item is selected.
  final void Function(int index) onSelected;

  /// Callback when hover state changes.
  final void Function(int? index) onHovered;

  /// The focus node managed by this sidebar.
  final FocusNode focusNode;

  /// Creates a new [SidebarWidget].
  const SidebarWidget({
    super.key,
    required this.items,
    required this.selectedIndex,
    this.hoveredIndex,
    required this.onSelected,
    required this.onHovered,
    required this.focusNode,
  });

  @override
  State<SidebarWidget> createState() => _SidebarWidgetState();
}

final class _SidebarWidgetState extends State<SidebarWidget> {
  void handleMouseEvent(term.MouseEvent event, int localX, int localY) {
    // Scroll and hover handled by ListView directly
  }

  @override
  Widget build(BuildContext context) {
    final listWidget = ListView.fromStrings(
      widget.items,
      selectedIndex: widget.selectedIndex,
      hoveredIndex: widget.hoveredIndex,
      selectedStyle: const Style(
        foreground: CharmColors.pepper,
        background: CharmColors.charple,
        modifiers: Modifier.bold,
      ),
      hoveredStyle: const Style(
        foreground: CharmColors.pepper,
        background: CharmColors.charple,
        modifiers: Modifier.dim,
      ),
      onSelect: (index) {
        widget.focusNode.requestFocus();
        widget.onSelected(index);
      },
      onHover: (index) {
        widget.onHovered(index);
      },
    );

    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: (hasFocus) {
        if (mounted) {
          setState(() {});
        }
      },
      onKeyEvent: (event) {
        switch (event.type) {
          case KeyType.up:
            final newIdx = (widget.selectedIndex - 1).clamp(
              0,
              widget.items.length - 1,
            );
            widget.onSelected(newIdx);
            return true;
          case KeyType.down:
            final newIdx = (widget.selectedIndex + 1).clamp(
              0,
              widget.items.length - 1,
            );
            widget.onSelected(newIdx);
            return true;
          default:
            return false;
        }
      },
      child: _SidebarRenderWidget(listWidget: listWidget),
    );
  }
}

final class _SidebarRenderWidget extends Widget {
  final ListView listWidget;

  const _SidebarRenderWidget({required this.listWidget});

  @override
  Element createElement() => _SidebarRenderWidgetElement(this);
}

final class _SidebarRenderWidgetElement extends Element {
  Element? childElement;

  _SidebarRenderWidgetElement(_SidebarRenderWidget super.widget);

  @override
  void mount(Element? parent) {
    super.mount(parent);
    rebuild();
  }

  @override
  void unmount() {
    childElement?.unmount();
    super.unmount();
  }

  @override
  void update(Widget newWidget) {
    super.update(newWidget);
    rebuild();
  }

  @override
  void rebuild() {
    final w = widget as _SidebarRenderWidget;
    if (childElement != null &&
        childElement!.widget.runtimeType == w.listWidget.runtimeType) {
      childElement!.update(w.listWidget);
    } else {
      childElement?.unmount();
      childElement = w.listWidget.createElement();
      childElement!.mount(this);
    }
  }

  @override
  void visitChildren(void Function(Element child) visitor) {
    if (childElement != null) visitor(childElement!);
  }

  @override
  Size performLayout(BoxConstraints constraints) {
    if (childElement != null) {
      return childElement!.layout(constraints);
    }
    return constraints.constrain(Size.zero);
  }

  @override
  void paint(Buffer buffer, Offset offset) {
    if (childElement != null) {
      childElement!.paint(buffer, offset);
    }
  }
}

/// A widget rendering the preview pane of the currently selected example.
final class PreviewPaneWidget extends Widget {
  /// The currently active example.
  final WidgetBookExample activeExample;

  /// The focus scope node managed by this preview pane.
  final FocusScopeNode focusNode;

  /// Optional callback executed when focus status transitions.
  final void Function(bool hasFocus)? onFocusChange;

  /// The estimated width passed to [WidgetBookExample.build], also used as
  /// the fallback hit-testing width before layout resolves the pane's actual
  /// [Element.size].
  final int contentWidth;

  /// The estimated height passed to [WidgetBookExample.build], also used as
  /// the fallback hit-testing height before layout resolves the pane's actual
  /// [Element.size].
  final int contentHeight;

  /// Creates a new [PreviewPaneWidget].
  const PreviewPaneWidget({
    super.key,
    required this.activeExample,
    required this.focusNode,
    this.onFocusChange,
    required this.contentWidth,
    required this.contentHeight,
  });

  @override
  Element createElement() => _PreviewPaneElement(this);
}

final class _PreviewPaneElement extends Element implements MouseEventHandler {
  Element? childElement;

  _PreviewPaneElement(PreviewPaneWidget super.widget);

  @override
  void mount(Element? parent) {
    super.mount(parent);
    rebuild();
  }

  @override
  void unmount() {
    childElement?.unmount();
    super.unmount();
  }

  @override
  void update(Widget newWidget) {
    super.update(newWidget);
    rebuild();
  }

  @override
  void rebuild() {
    final w = widget as PreviewPaneWidget;
    final exampleWidget = w.activeExample.build(
      focusDemoPane: w.focusNode.hasFocus,
      width: w.contentWidth,
      height: w.contentHeight,
    );
    final childWidget = FocusScope(
      focusNode: w.focusNode,
      onFocusChange: w.onFocusChange,
      onKeyEvent: (event) {
        if (event.type == KeyType.escape || event.key == 'escape') {
          return false;
        }
        if (w.activeExample.handleKeyEvent(event)) {
          markNeedsBuild();
          return true;
        }
        return false;
      },
      child: exampleWidget,
    );
    if (childElement != null &&
        childElement!.widget.runtimeType == childWidget.runtimeType) {
      childElement!.update(childWidget);
    } else {
      childElement?.unmount();
      childElement = childWidget.createElement();
      childElement!.mount(this);
    }
  }

  @override
  void visitChildren(void Function(Element child) visitor) {
    if (childElement != null) visitor(childElement!);
  }

  @override
  Size performLayout(BoxConstraints constraints) {
    if (childElement != null) {
      return childElement!.layout(constraints);
    }
    return constraints.constrain(Size.zero);
  }

  @override
  void paint(Buffer buffer, Offset offset) {
    if (childElement != null) {
      childElement!.paint(buffer, offset);
    }
  }

  @override
  void handleMouseEvent(term.MouseEvent event, int localX, int localY) {
    final w = widget as PreviewPaneWidget;
    final hasLayout = constraints != null;
    final actualWidth = hasLayout ? size.width : w.contentWidth;
    final actualHeight = hasLayout ? size.height : w.contentHeight;
    final inBounds =
        localX >= 0 &&
        localX < actualWidth &&
        localY >= 0 &&
        localY < actualHeight;
    if (event.type == term.MouseEventType.press &&
        inBounds &&
        !w.focusNode.hasFocus) {
      w.focusNode.requestFocus();
    }
    if (event.type == term.MouseEventType.move &&
        !w.activeExample.wantsMouseHoverRebuild) {
      return;
    }
    w.activeExample.handleMouseEvent(
      event,
      localX,
      localY,
      actualWidth,
      actualHeight,
    );
    markNeedsBuild();
  }
}

/// A overlay dialog displaying advanced text-editing shortcuts.
final class HelpDialog extends Widget {
  /// Creates a [HelpDialog] widget.
  const HelpDialog({super.key});

  @override
  Element createElement() => _HelpDialogElement(this);
}

final class _HelpDialogElement extends Element {
  _HelpDialogElement(super.widget);

  @override
  Size performLayout(BoxConstraints constraints) {
    return constraints.constrain(const Size(62, 16));
  }

  @override
  void paint(Buffer buffer, Offset offset) {
    final startX = offset.dx.toInt();
    final startY = offset.dy.toInt();
    final dialogWidth = 62;
    final dialogHeight = 16;

    final borderStyle = const Style(
      foreground: CharmColors.julep,
      background: CharmColors.bbq,
    );
    final titleStyle = const Style(
      foreground: CharmColors.soda,
      background: CharmColors.charple,
      modifiers: Modifier.bold,
    );
    final keyStyle = const Style(
      foreground: CharmColors.tang,
      background: CharmColors.bbq,
      modifiers: Modifier.bold,
    );
    final descStyle = const Style(
      foreground: CharmColors.soda,
      background: CharmColors.bbq,
    );
    final hintStyle = const Style(
      foreground: CharmColors.squid,
      background: CharmColors.bbq,
      modifiers: Modifier.italic,
    );

    buffer.writeString(
      startX,
      startY,
      '┌${'─' * (dialogWidth - 2)}┐',
      borderStyle,
    );

    final titleText = ' ADVANCED EDITING SHORTCUTS ';
    final titleX = startX + (dialogWidth - titleText.length) ~/ 2;
    buffer.writeString(titleX, startY, titleText, titleStyle);

    final lines = [
      ('Ctrl + Left Arrow', 'Move back one word'),
      ('Ctrl + Right Arrow', 'Move forward one word'),
      ('Home / Ctrl+Shift+Left', 'Move to start of line'),
      ('End / Ctrl+Shift+Right', 'Move to end of line'),
      ('Ctrl + W', 'Delete word backward'),
      ('Ctrl + Delete / Ctrl + D', 'Delete word forward'),
      ('Ctrl + K', 'Delete cursor to end of line'),
      ('Ctrl + Backspace', 'Delete cursor to start of line'),
      ('Ctrl + Z / Alt + Z', 'Undo last operation'),
      ('Ctrl + Y / Alt + Y', 'Redo last operation'),
      ('F10 / Ctrl + P', 'Toggle paint size debug'),
      ('F12 / Ctrl + O', 'Toggle mouse hover debug'),
    ];

    for (var i = 0; i < dialogHeight - 2; i++) {
      final y = startY + 1 + i;
      buffer.writeString(
        startX,
        y,
        '│${' ' * (dialogWidth - 2)}│',
        borderStyle,
      );

      if (i > 0 && i - 1 < lines.length) {
        final item = lines[i - 1];
        buffer.writeString(startX + 3, y, item.$1, keyStyle);
        buffer.writeString(startX + 28, y, ': ${item.$2}', descStyle);
      } else if (i == dialogHeight - 3) {
        final closeText = ' Press any key to close ';
        final closeX = startX + (dialogWidth - closeText.length) ~/ 2;
        buffer.writeString(closeX, y, closeText, hintStyle);
      }
    }

    buffer.writeString(
      startX,
      startY + dialogHeight - 1,
      '└${'─' * (dialogWidth - 2)}┘',
      borderStyle,
    );
  }
}

/// A full-screen widget that blocks clicks to widgets beneath it and dismisses the overlay on click.
final class ModalDismissBarrier extends Widget {
  /// The child widget.
  final Widget child;

  /// Callback when the barrier is clicked.
  final void Function() onDismiss;

  /// Creates a new [ModalDismissBarrier].
  const ModalDismissBarrier({
    super.key,
    required this.child,
    required this.onDismiss,
  });

  @override
  Element createElement() => _ModalDismissBarrierElement(this);
}

final class _ModalDismissBarrierElement extends Element {
  Element? childElement;

  _ModalDismissBarrierElement(ModalDismissBarrier super.widget);

  @override
  void mount(Element? parent) {
    super.mount(parent);
    rebuild();
  }

  @override
  void unmount() {
    childElement?.unmount();
    super.unmount();
  }

  @override
  void update(Widget newWidget) {
    super.update(newWidget);
    rebuild();
  }

  @override
  void rebuild() {
    final w = widget as ModalDismissBarrier;
    if (childElement != null &&
        childElement!.widget.runtimeType == w.child.runtimeType) {
      childElement!.update(w.child);
    } else {
      childElement?.unmount();
      childElement = w.child.createElement();
      childElement!.mount(this);
    }
  }

  @override
  void visitChildren(void Function(Element child) visitor) {
    if (childElement != null) visitor(childElement!);
  }

  @override
  Size performLayout(BoxConstraints constraints) {
    if (childElement != null) {
      childElement!.layout(constraints);
    }
    return constraints.constrain(
      Size(constraints.maxWidth, constraints.maxHeight),
    );
  }

  @override
  void paint(Buffer buffer, Offset offset) {
    if (childElement != null) {
      childElement!.paint(buffer, offset);
    }
  }

  void handleMouseEvent(term.MouseEvent event, int localX, int localY) {
    if (event.type == term.MouseEventType.press) {
      (widget as ModalDismissBarrier).onDismiss();
    }
  }
}
