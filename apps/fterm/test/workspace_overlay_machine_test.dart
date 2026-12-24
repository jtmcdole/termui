import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fterm/src/workspace/relay_connection_models.dart';
import 'package:fterm/src/workspace/workspace_overlay_machine.dart';
import 'package:fterm/src/workspace/workspace_overlay_types.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart'
    show DroppedFileSource, MemoryDroppedFileSource;
import 'package:termui_cast_protocol/termui_cast_protocol.dart' show SessionId;

final class _OverlayHarness {
  final List<String> log = <String>[];
  final Map<String, List<FtermOverlay>> observedOverlays =
      <String, List<FtermOverlay>>{};
  late final WorkspaceOverlayMachine machine;

  _OverlayHarness() {
    machine = WorkspaceOverlayMachine(
      onDisarmLeader: () => _record('disarmLeader'),
      onEnsureAboutInitialized: () => _record('ensureAboutInitialized'),
      onEnsureLicensesLoaded: () => _record('ensureLicensesLoaded'),
      onCaptureWhatsNewSnapshot: () => _record('captureWhatsNew'),
      onClearWhatsNewSnapshot: () => _record('clearWhatsNew'),
      onCaptureCommandPaletteSnapshot: () => _record('capturePalette'),
      onCommitCommandPalettePreview: () => _record('commitPalette'),
      onRollbackCommandPalettePreview: () => _record('rollbackPalette'),
      onCancelUploadCoordinator: (_) => _record('cancelUpload'),
    );
  }

  void _record(String event) {
    log.add(event);
    (observedOverlays[event] ??= <FtermOverlay>[]).add(machine.activeOverlay);
  }

  void clearLog() {
    log.clear();
    observedOverlays.clear();
  }
}

DroppedFileSource _memoryFile(String name) => MemoryDroppedFileSource(
  name: name,
  bytes: Uint8List.fromList(const <int>[1, 2, 3]),
);

void main() {
  group('WorkspaceOverlayMachine', () {
    test('starts closed with clean default state', () {
      final harness = _OverlayHarness();
      final m = harness.machine;
      addTearDown(m.dispose);

      expect(m.activeOverlay, FtermOverlay.none);
      expect(m.lastSettingsSection, FtermSettingsSection.interface);
      expect(m.recentCommandIds, isEmpty);
      expect(m.pendingUploadFiles, isEmpty);
      expect(m.stagedUploadSessionRef, isNull);
      expect(m.consumeRequestedSettingsSection(), isNull);
      expect(m.consumeRequestedCommandPaletteInput(), isNull);
      expect(harness.log, isEmpty);
      expect(() => m.recentCommandIds.add('cmd'), throwsUnsupportedError);
      expect(
        () => m.pendingUploadFiles.add(_memoryFile('a.txt')),
        throwsUnsupportedError,
      );
    });

    test(
      'opens every leaf overlay, ignores same-state open, and dismisses',
      () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        const leafOverlays = <FtermOverlay>[
          FtermOverlay.sessionPicker,
          FtermOverlay.settings,
          FtermOverlay.stats,
          FtermOverlay.rename,
          FtermOverlay.help,
          FtermOverlay.thanks,
        ];

        expect(m.open(FtermOverlay.none), isFalse);
        expect(harness.log, isEmpty);

        for (final overlay in leafOverlays) {
          harness.clearLog();
          expect(m.open(overlay), isTrue);
          expect(m.activeOverlay, overlay);
          expect(harness.log, ['disarmLeader']);
          expect(harness.observedOverlays['disarmLeader'], [overlay]);

          // Re-opening the active overlay is a no-op.
          harness.clearLog();
          expect(m.open(overlay), isFalse);
          expect(harness.log, isEmpty);
        }

        // Direct close via open(FtermOverlay.none).
        harness.clearLog();
        expect(m.open(FtermOverlay.none), isTrue);
        expect(m.activeOverlay, FtermOverlay.none);
        expect(harness.log, ['disarmLeader']);
        expect(harness.observedOverlays['disarmLeader'], [FtermOverlay.none]);

        // Dismiss while open closes to none and disarms leader.
        expect(m.open(FtermOverlay.help), isTrue);
        harness.clearLog();
        m.dismiss();
        expect(m.activeOverlay, FtermOverlay.none);
        expect(harness.log, ['disarmLeader']);
        expect(harness.observedOverlays['disarmLeader'], [FtermOverlay.none]);

        // Dismiss while already closed still disarms leader.
        harness.clearLog();
        m.dismiss();
        expect(m.activeOverlay, FtermOverlay.none);
        expect(harness.log, ['disarmLeader']);
      },
    );

    group('aboutGroup composite & licenses dismiss chain', () {
      test('initializes aboutGroup once across sibling switches and loads licenses', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        expect(m.open(FtermOverlay.about), isTrue);
        expect(m.activeOverlay, FtermOverlay.about);
        expect(harness.log, ['disarmLeader', 'ensureAboutInitialized']);
        expect(harness.observedOverlays['ensureAboutInitialized'], [
          FtermOverlay.about,
        ]);

        // Switching inside aboutGroup does not re-enter aboutGroup.
        harness.clearLog();
        expect(m.open(FtermOverlay.feedback), isTrue);
        expect(m.activeOverlay, FtermOverlay.feedback);
        expect(harness.log, ['disarmLeader']);

        harness.clearLog();
        expect(m.open(FtermOverlay.licenses), isTrue);
        expect(m.activeOverlay, FtermOverlay.licenses);
        expect(harness.log, ['disarmLeader', 'ensureLicensesLoaded']);
        expect(harness.observedOverlays['ensureLicensesLoaded'], [
          FtermOverlay.licenses,
        ]);

        // Dismiss chain: licenses -> about -> none.
        harness.clearLog();
        m.dismiss();
        expect(m.activeOverlay, FtermOverlay.about);
        expect(harness.log, ['disarmLeader']);
        expect(harness.observedOverlays['disarmLeader'], [FtermOverlay.about]);

        harness.clearLog();
        m.dismiss();
        expect(m.activeOverlay, FtermOverlay.none);
        expect(harness.log, ['disarmLeader']);
        expect(harness.observedOverlays['disarmLeader'], [FtermOverlay.none]);

        // Re-entering aboutGroup after leaving calls ensureAboutInitialized again.
        harness.clearLog();
        expect(m.open(FtermOverlay.feedback), isTrue);
        expect(m.activeOverlay, FtermOverlay.feedback);
        expect(harness.log, ['disarmLeader', 'ensureAboutInitialized']);
        expect(harness.observedOverlays['ensureAboutInitialized'], [
          FtermOverlay.feedback,
        ]);
      });

      test('direct open of licenses initializes aboutGroup then loads licenses, and open(none) closes directly', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        expect(m.open(FtermOverlay.licenses), isTrue);
        expect(m.activeOverlay, FtermOverlay.licenses);
        expect(harness.log, [
          'disarmLeader',
          'ensureAboutInitialized',
          'ensureLicensesLoaded',
        ]);
        expect(harness.observedOverlays['ensureAboutInitialized'], [
          FtermOverlay.licenses,
        ]);
        expect(harness.observedOverlays['ensureLicensesLoaded'], [
          FtermOverlay.licenses,
        ]);

        // Direct open(none) skips about and closes immediately.
        harness.clearLog();
        expect(m.open(FtermOverlay.none), isTrue);
        expect(m.activeOverlay, FtermOverlay.none);
        expect(harness.log, ['disarmLeader']);
      });
    });

    group('whatsNew snapshot lifecycle', () {
      test('captures snapshot on entry and clears on dismiss or direct overlay switch', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        expect(m.open(FtermOverlay.whatsNew), isTrue);
        expect(m.activeOverlay, FtermOverlay.whatsNew);
        expect(harness.log, ['disarmLeader', 'captureWhatsNew']);
        expect(harness.observedOverlays['captureWhatsNew'], [
          FtermOverlay.whatsNew,
        ]);

        // Direct switch to settings clears snapshot with settings already visible.
        harness.clearLog();
        expect(m.open(FtermOverlay.settings), isTrue);
        expect(m.activeOverlay, FtermOverlay.settings);
        expect(harness.log, ['clearWhatsNew', 'disarmLeader']);
        expect(harness.observedOverlays['clearWhatsNew'], [
          FtermOverlay.settings,
        ]);

        // Re-open whatsNew then dismiss clears snapshot with none already visible.
        expect(m.open(FtermOverlay.whatsNew), isTrue);
        harness.clearLog();
        m.dismiss();
        expect(m.activeOverlay, FtermOverlay.none);
        expect(harness.log, ['clearWhatsNew', 'disarmLeader']);
        expect(harness.observedOverlays['clearWhatsNew'], [FtermOverlay.none]);
      });
    });

    group('commandPalette preview lifecycle & input', () {
      test('rolls back uncommitted preview on dismiss and on direct switch to settings', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        expect(m.openCommandPalette(initialInput: '%'), isTrue);
        expect(m.activeOverlay, FtermOverlay.commandPalette);
        expect(m.consumeRequestedCommandPaletteInput(), '%');
        expect(m.consumeRequestedCommandPaletteInput(), isNull);
        expect(harness.log, ['disarmLeader', 'capturePalette']);
        expect(harness.observedOverlays['capturePalette'], [
          FtermOverlay.commandPalette,
        ]);

        // Direct switch to settings rolls back uncommitted preview synchronously.
        harness.clearLog();
        expect(m.open(FtermOverlay.settings), isTrue);
        expect(m.activeOverlay, FtermOverlay.settings);
        expect(harness.log, ['rollbackPalette', 'disarmLeader']);
        expect(harness.observedOverlays['rollbackPalette'], [
          FtermOverlay.settings,
        ]);

        // Re-open and dismiss rolls back uncommitted preview with activeOverlay == none.
        expect(m.openCommandPalette(), isTrue);
        expect(m.consumeRequestedCommandPaletteInput(), '>');
        harness.clearLog();
        m.dismiss();
        expect(m.activeOverlay, FtermOverlay.none);
        expect(harness.log, ['rollbackPalette', 'disarmLeader']);
        expect(harness.observedOverlays['rollbackPalette'], [
          FtermOverlay.none,
        ]);
      });

      test('commitCommandPalettePreview prevents rollback on exit and resets on next open', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        expect(m.openCommandPalette(initialInput: ':10'), isTrue);
        harness.clearLog();

        m.commitCommandPalettePreview();
        expect(harness.log, ['commitPalette']);
        expect(harness.observedOverlays['commitPalette'], [
          FtermOverlay.commandPalette,
        ]);

        harness.clearLog();
        m.dismiss();
        expect(m.activeOverlay, FtermOverlay.none);
        expect(harness.log, ['disarmLeader']);
        expect(harness.log, isNot(contains('rollbackPalette')));

        // Next palette open starts uncommitted again.
        expect(m.openCommandPalette(initialInput: '%needle'), isTrue);
        harness.clearLog();
        m.dismiss();
        expect(harness.log, ['rollbackPalette', 'disarmLeader']);
      });

      test('openCommandPalette while already open updates input without re-entering', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        expect(m.openCommandPalette(initialInput: '>'), isTrue);
        expect(m.consumeRequestedCommandPaletteInput(), '>');
        harness.clearLog();

        expect(m.openCommandPalette(initialInput: ':50%'), isTrue);
        expect(m.activeOverlay, FtermOverlay.commandPalette);
        expect(m.consumeRequestedCommandPaletteInput(), ':50%');
        expect(harness.log, isEmpty);
      });

      test(
        'openSettings records and consumes requestedSettingsTransferMode',
        () {
          final harness = _OverlayHarness();
          final m = harness.machine;
          addTearDown(m.dispose);

          expect(m.consumeRequestedSettingsTransferMode(), isNull);
          expect(m.openSettings(transferMode: .exportBundle), isTrue);
          expect(m.activeOverlay, FtermOverlay.settings);
          expect(
            m.consumeRequestedSettingsTransferMode(),
            equals(SettingsTransferMode.exportBundle),
          );
          expect(m.consumeRequestedSettingsTransferMode(), isNull);
        },
      );

      test('explicit rollbackCommandPalettePreview invokes callback outside palette', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        m.rollbackCommandPalettePreview();
        expect(harness.log, ['rollbackPalette']);
        expect(harness.observedOverlays['rollbackPalette'], [
          FtermOverlay.none,
        ]);
      });
    });

    group('fileUpload staging & upload-cancel parity', () {
      test('rejects empty files without transitioning or firing callbacks', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        final staged = m.stageFileUpload(
          sessionRef: const (
            connectionId: migratedDefaultRelayConnectionId,
            sessionId: SessionId('sess-1'),
          ),
          files: const <DroppedFileSource>[],
        );
        expect(staged, isFalse);
        expect(m.activeOverlay, FtermOverlay.none);
        expect(m.stagedUploadSessionRef, isNull);
        expect(m.pendingUploadFiles, isEmpty);
        expect(harness.log, isEmpty);
      });

      test(
        'dismiss from fileUpload clears staged files before cancelling upload',
        () {
          final harness = _OverlayHarness();
          final m = harness.machine;
          addTearDown(m.dispose);

          List<DroppedFileSource>? filesAtCancel;
          RemoteSessionRef? sessionAtCancel;
          FtermOverlay? overlayAtCancel;
          late final WorkspaceOverlayMachine machine;
          machine = WorkspaceOverlayMachine(
            onDisarmLeader: () {},
            onEnsureAboutInitialized: () {},
            onEnsureLicensesLoaded: () {},
            onCaptureWhatsNewSnapshot: () {},
            onClearWhatsNewSnapshot: () {},
            onCaptureCommandPaletteSnapshot: () {},
            onCommitCommandPalettePreview: () {},
            onRollbackCommandPalettePreview: () {},
            onCancelUploadCoordinator: (_) {
              filesAtCancel = machine.pendingUploadFiles;
              sessionAtCancel = machine.stagedUploadSessionRef;
              overlayAtCancel = machine.activeOverlay;
            },
          );
          addTearDown(machine.dispose);

          final mutableFiles = <DroppedFileSource>[_memoryFile('a.bin')];
          const ref1 = (
            connectionId: migratedDefaultRelayConnectionId,
            sessionId: SessionId('sess-1'),
          );
          expect(
            machine.stageFileUpload(sessionRef: ref1, files: mutableFiles),
            isTrue,
          );
          mutableFiles.add(_memoryFile('mutated.bin'));
          expect(machine.pendingUploadFiles, hasLength(1));
          expect(machine.stagedUploadSessionRef, ref1);
          expect(machine.activeOverlay, FtermOverlay.fileUpload);

          machine.dismiss();
          expect(machine.activeOverlay, FtermOverlay.none);
          expect(machine.pendingUploadFiles, isEmpty);
          expect(machine.stagedUploadSessionRef, isNull);
          expect(filesAtCancel, isEmpty);
          expect(sessionAtCancel, isNull);
          expect(overlayAtCancel, FtermOverlay.none);

          // Also check harness event order on dismiss from fileUpload.
          expect(
            m.stageFileUpload(
              sessionRef: const (
                connectionId: migratedDefaultRelayConnectionId,
                sessionId: SessionId('sess-2'),
              ),
              files: <DroppedFileSource>[_memoryFile('b.bin')],
            ),
            isTrue,
          );
          harness.clearLog();
          m.dismiss();
          expect(harness.log, ['disarmLeader', 'cancelUpload']);
          expect(harness.observedOverlays['cancelUpload'], [FtermOverlay.none]);
        },
      );

      test('cancelFileUpload cancels upload and closes fileUpload overlay', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        expect(
          m.stageFileUpload(
            sessionRef: const (
              connectionId: migratedDefaultRelayConnectionId,
              sessionId: SessionId('sess-1'),
            ),
            files: <DroppedFileSource>[_memoryFile('report.pdf')],
          ),
          isTrue,
        );
        harness.clearLog();

        m.cancelFileUpload();
        expect(m.activeOverlay, FtermOverlay.none);
        expect(m.pendingUploadFiles, isEmpty);
        expect(m.stagedUploadSessionRef, isNull);
        expect(harness.log, ['disarmLeader', 'cancelUpload']);
        expect(harness.observedOverlays['cancelUpload'], [FtermOverlay.none]);
      });

      test(
        'switching directly from fileUpload to settings does NOT cancel upload',
        () {
          final harness = _OverlayHarness();
          final m = harness.machine;
          addTearDown(m.dispose);

          final file = _memoryFile('archive.tar.gz');
          const uploadRef = (
            connectionId: migratedDefaultRelayConnectionId,
            sessionId: SessionId('sess-upload'),
          );
          expect(
            m.stageFileUpload(
              sessionRef: uploadRef,
              files: <DroppedFileSource>[file],
            ),
            isTrue,
          );
          harness.clearLog();

          expect(m.open(FtermOverlay.settings), isTrue);
          expect(m.activeOverlay, FtermOverlay.settings);
          expect(m.stagedUploadSessionRef, uploadRef);
          expect(m.pendingUploadFiles, [file]);
          expect(harness.log, ['disarmLeader']);
          expect(harness.log, isNot(contains('cancelUpload')));

          // Explicit cancelFileUpload while on settings cancels upload without leaving settings.
          harness.clearLog();
          m.cancelFileUpload();
          expect(m.activeOverlay, FtermOverlay.settings);
          expect(m.stagedUploadSessionRef, isNull);
          expect(m.pendingUploadFiles, isEmpty);
          expect(harness.log, ['disarmLeader', 'cancelUpload']);
          expect(harness.observedOverlays['cancelUpload'], [
            FtermOverlay.settings,
          ]);
        },
      );

      test('clean upload completion via clearStagedUploadFiles + open(none) does not cancel', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        expect(
          m.stageFileUpload(
            sessionRef: const (
              connectionId: migratedDefaultRelayConnectionId,
              sessionId: SessionId('sess-ok'),
            ),
            files: <DroppedFileSource>[_memoryFile('done.txt')],
          ),
          isTrue,
        );
        harness.clearLog();

        m.clearStagedUploadFiles();
        expect(m.stagedUploadSessionRef, isNull);
        expect(m.pendingUploadFiles, isEmpty);
        expect(m.open(FtermOverlay.none), isTrue);
        expect(m.activeOverlay, FtermOverlay.none);
        expect(harness.log, ['disarmLeader']);
        expect(harness.log, isNot(contains('cancelUpload')));
      });
    });

    group('settings section memory & MRU command history', () {
      test('tracks lastSettingsSection and consume-once requested section', () {
        final harness = _OverlayHarness();
        final m = harness.machine;
        addTearDown(m.dispose);

        expect(
          m.openSettings(initialSection: FtermSettingsSection.shaders),
          isTrue,
        );
        expect(m.activeOverlay, FtermOverlay.settings);
        expect(m.lastSettingsSection, FtermSettingsSection.shaders);
        expect(
          m.consumeRequestedSettingsSection(),
          FtermSettingsSection.shaders,
        );
        expect(m.consumeRequestedSettingsSection(), isNull);
        expect(harness.log, ['disarmLeader']);

        // Calling openSettings while already open updates section without disarming again.
        harness.clearLog();
        expect(
          m.openSettings(initialSection: FtermSettingsSection.themes),
          isTrue,
        );
        expect(m.lastSettingsSection, FtermSettingsSection.themes);
        expect(
          m.consumeRequestedSettingsSection(),
          FtermSettingsSection.themes,
        );
        expect(harness.log, isEmpty);

        // rememberSettingsSection updates lastSettingsSection without setting requested section.
        m.rememberSettingsSection(FtermSettingsSection.keyboard);
        expect(m.lastSettingsSection, FtermSettingsSection.keyboard);
        expect(m.consumeRequestedSettingsSection(), isNull);
      });

      test(
        'recentCommandIds deduplicates, ignores empty strings, and caps at 20',
        () {
          final harness = _OverlayHarness();
          final m = harness.machine;
          addTearDown(m.dispose);

          m.recordRecentCommand('');
          expect(m.recentCommandIds, isEmpty);

          for (var i = 1; i <= 25; i++) {
            m.recordRecentCommand('cmd-$i');
          }
          expect(m.recentCommandIds, hasLength(20));
          expect(m.recentCommandIds.first, 'cmd-25');
          expect(m.recentCommandIds.last, 'cmd-6');

          // Re-recording an existing command promotes it to front without changing length.
          m.recordRecentCommand('cmd-10');
          expect(m.recentCommandIds, hasLength(20));
          expect(m.recentCommandIds.first, 'cmd-10');
          expect(
            m.recentCommandIds.where((id) => id == 'cmd-10'),
            hasLength(1),
          );
        },
      );
    });

    group('dispose safety & post-dispose no-op semantics', () {
      test(
        'dispose while in commandPalette does not fire rollback callback',
        () {
          final harness = _OverlayHarness();
          final m = harness.machine;

          expect(m.openCommandPalette(initialInput: '%test'), isTrue);
          harness.clearLog();

          m.dispose();
          m.dispose(); // Idempotent.
          expect(harness.log, isEmpty);
        },
      );

      test(
        'dispose while in whatsNew does not fire clear snapshot callback',
        () {
          final harness = _OverlayHarness();
          final m = harness.machine;

          expect(m.open(FtermOverlay.whatsNew), isTrue);
          harness.clearLog();

          m.dispose();
          expect(harness.log, isEmpty);
        },
      );

      test(
        'dispose while in fileUpload does not fire cancel upload callback',
        () {
          final harness = _OverlayHarness();
          final m = harness.machine;

          expect(
            m.stageFileUpload(
              sessionRef: const (
                connectionId: migratedDefaultRelayConnectionId,
                sessionId: SessionId('sess-dispose'),
              ),
              files: <DroppedFileSource>[_memoryFile('d.bin')],
            ),
            isTrue,
          );
          harness.clearLog();

          m.dispose();
          expect(harness.log, isEmpty);
        },
      );

      test('all mutating and consuming methods are no-ops after dispose', () {
        final harness = _OverlayHarness();
        final m = harness.machine;

        expect(
          m.openSettings(initialSection: FtermSettingsSection.shell),
          isTrue,
        );
        expect(m.openCommandPalette(initialInput: '>hi'), isTrue);
        m.recordRecentCommand('cmd-before');
        harness.clearLog();

        m.dispose();
        expect(harness.log, isEmpty);

        expect(m.open(FtermOverlay.help), isFalse);
        expect(
          m.openSettings(initialSection: FtermSettingsSection.updates),
          isFalse,
        );
        m.rememberSettingsSection(FtermSettingsSection.system);
        expect(m.consumeRequestedSettingsSection(), isNull);
        expect(m.openCommandPalette(initialInput: ':1'), isFalse);
        expect(m.consumeRequestedCommandPaletteInput(), isNull);
        m.recordRecentCommand('cmd-after');
        expect(
          m.stageFileUpload(
            sessionRef: const (
              connectionId: migratedDefaultRelayConnectionId,
              sessionId: SessionId('sess-after'),
            ),
            files: <DroppedFileSource>[_memoryFile('after.txt')],
          ),
          isFalse,
        );
        m.clearStagedUploadFiles();
        m.commitCommandPalettePreview();
        m.rollbackCommandPalettePreview();
        m.dismiss();
        m.cancelFileUpload();

        expect(harness.log, isEmpty);
        expect(m.activeOverlay, FtermOverlay.commandPalette);
        expect(m.lastSettingsSection, FtermSettingsSection.shell);
        expect(m.recentCommandIds, ['cmd-before']);
      });
    });
  });
}
