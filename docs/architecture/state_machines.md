# Hierarchical State Machines (HSM) Reference

This document maps the `package:hierarchical_state_machine` blueprints used across `apps/termui_cast/caster_cli` and `apps/fterm` (introduced and refactored in PRs [#558](https://github.com/jtmcdole/termui/pull/558), [#559](https://github.com/jtmcdole/termui/pull/559), and [#560](https://github.com/jtmcdole/termui/pull/560)).

| Machine | Package | Source | Key HSM Features |
| :--- | :--- | :--- | :--- |
| `CasterConnectionMachine` | `termui_caster_cli` | `apps/termui_cast/caster_cli/lib/src/caster_state_machine.dart` | `streaming`-scoped `ParallelBlueprint`, `ChoiceBlueprint`, `defer`, `BasicBlueprint.terminate`, owned timers and HTTP abort |
| `WorkspaceOverlayMachine` | `fterm` | `apps/fterm/lib/src/workspace/workspace_overlay_machine.dart` | Composite `open` and `aboutGroup` superstates, `TransitionBlueprint.any`, guarded preview exit hooks |
| `ShaderGuardMachine` | `fterm` | `apps/fterm/lib/src/workspace/shader_guard_machine.dart` | Composite `stopped` superstate (`autoRecoverableStopped` vs `manualStopped`), 3-in-60s auto-recovery budget |
| `RelayConnectionMachine` | `fterm` | `apps/fterm/lib/src/workspace/relay_connection_machine.dart` | Composite `recoverable` superstate isolating `authFailed` from stale transport disconnects |
| `WorkspaceLifecycleMachine` | `fterm` | `apps/fterm/lib/src/workspace/workspace_lifecycle_machine.dart` | `ParallelBlueprint` (`startup` + `geometry`), `BasicBlueprint.terminate` |

> **Diagram generation note:** These diagrams were transcribed directly from the compiled blueprints rather than `PlantUmlEncoder.encode()`. See [jtmcdole/hierarchical-state-machine.dart#5](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/5) for the `ParallelBlueprint` and `TransitionBlueprint.any(...)` gaps in `PlantUmlEncoder` v2.4.0.

---

## 1. `CasterConnectionMachine` (`caster-connection`)

Governs relay connection lifecycle, jittered/protocol-mismatch backoff, session registration, server revision probing, and graceful shutdown draining. Placing the `ParallelBlueprint` inside `streaming` ensures that leaving `streaming` aborts both regions atomically and discards any deferred `probeRequested` events instead of probing while offline.

```mermaid
stateDiagram-v2
    [*] --> idle

    idle --> active : start
    idle --> draining : beginShutdown / recordShutdownFromIdle
    idle --> terminated : stop

    state active {
        [*] --> connecting

        state connecting {
            %% entry: bump connectEpoch, arm authTimer, onConnectAttempt
            %% exit: cancel authTimer
        }

        connecting --> streaming : connected
        connecting --> reconnectBackoff : connectionFailed, disconnected / recordDisconnectAttempt

        state streaming {
            state registration {
                [*] --> awaitingRegistration
                awaitingRegistration --> registered : registered / resetAttempts
                registered --> registered : registered / resetAttempts
            }
            --
            state revisionProbe {
                [*] --> revisionUnprobed
                state revisionProbeChoice <<choice>>

                revisionUnprobed --> revisionProbing : probeRequested [canStartRevisionProbe]
                revisionIdle --> revisionProbing : probeRequested [canStartRevisionProbe]

                revisionProbing --> revisionProbeChoice : probeCompleted [isCurrentProbeGeneration]
                note right of revisionProbing
                    defer: probeRequested
                    entry: start HEAD/prober
                    exit: abort active probe
                end note

                revisionProbeChoice --> revisionIdle : [isFirstBaselineProbe] / recordBaselineRevision
                revisionProbeChoice --> revisionIdle : [isNullOrMatchingRevision]
                revisionProbeChoice --> revisionReconnectDeferred : [shouldDeferRevisionReconnect] / recordDeferred
                revisionProbeChoice --> revisionIdle : [else] / requestRevisionReconnect

                revisionReconnectDeferred --> revisionReconnectDeferred : probeRequested [periodic] / startRollbackProbe
                revisionReconnectDeferred --> revisionIdle : probeCompleted [matching] / clearDeferred
                revisionReconnectDeferred --> revisionIdle : probeCompleted [changed & uploadsIdle] / requestReconnect
                revisionReconnectDeferred --> revisionReconnectDeferred : probeCompleted [currentGen] / finishInPlace
                revisionReconnectDeferred --> revisionIdle : uploadsIdle / releaseDeferredReconnect
            }
        }

        streaming --> reconnectBackoff : disconnected / recordDisconnectAttempt

        state reconnectBackoff {
            %% entry: bump connectEpoch, arm reconnectTimer
            %% exit: cancel reconnectTimer
        }

        reconnectBackoff --> connecting : retryTimerFired
    }

    active --> connecting : checkIn / resetAttempts
    active --> draining : beginShutdown / recordShutdownFromActive
    active --> terminated : stop

    draining --> terminated : stop
    terminated --> [*]
```

---

## 2. `WorkspaceOverlayMachine` (`fterm-workspace-overlay`)

Owns active modal overlays (`FtermOverlay`), leader-chord disarming, `aboutGroup` lazy initialization, `licenses -> about -> closed` dismiss chaining, preview snapshot lifecycles for `whatsNew` and `commandPalette`, and file-upload cancellation strictly on `dismiss` or `cancelFileUpload` (switching directly to another overlay leaves an active upload running).

```mermaid
stateDiagram-v2
    [*] --> closed

    closed --> closed : dismiss / disarmLeader
    closed --> open : open(overlay) / disarmLeader

    state open {
        state connect
        state sessionPicker
        state settings
        state stats
        state rename
        state help
        state thanks

        state aboutGroup {
            state about
            state feedback
            state licenses
            licenses --> about : dismiss / disarmLeader
            note right of aboutGroup
                entry: onEnsureAboutInitialized
                open(about|feedback|licenses) stays inside group
                licenses entry: onEnsureLicensesLoaded
            end note
        }

        state fileUpload {
            %% cancelUpload fires only on dismiss or cancelFileUpload
            %% switching to another overlay leaves upload running
        }

        state whatsNew {
            %% entry: onCaptureWhatsNewSnapshot
            %% exit (!disposing): onClearWhatsNewSnapshot
        }

        state commandPalette {
            %% entry: onCaptureCommandPaletteSnapshot
            %% exit (!disposing & !committed): onRollbackCommandPalettePreview
        }
    }

    open --> closed : dismiss / disarmLeader
    open --> open : open(target) / disarmLeader
    fileUpload --> closed : dismiss, cancelFileUpload / clearStaged + disarmLeader + cancelUpload

    note left of closed
        root internal handler:
        cancelFileUpload / clearStaged + disarmLeader + cancelUpload
    end note
```

---

## 3. `ShaderGuardMachine` (`fterm-shader-guard`)

Tracks GPU shader Emergency Stop state and bounded automatic recovery (3 recoveries within a 60-second sliding window). Manual stops cannot be downgraded or resumed by watchdog events; exhausting the auto-recovery budget latches a permanent `manualStopped` state until the user manually resumes.

```mermaid
stateDiagram-v2
    [*] --> healthy

    healthy --> autoRecoverableStopped : trigger [autoRecoverable] / enterAutoRecoverableStop
    healthy --> manualStopped : trigger [manual] / enterManualStop

    state stopped {
        [*] --> manualStopped

        autoRecoverableStopped --> manualStopped : trigger [manual] / enterManualStop
        autoRecoverableStopped --> autoRecoverableStopped : trigger [updatedReason] / updateReason
        autoRecoverableStopped --> manualStopped : tryAutoResume [budgetExhausted] / latchAutoRecoveryExhausted

        manualStopped --> manualStopped : trigger [manual & updatedReason] / updateReason

        note right of manualStopped
            Ignores watchdog trigger (autoRecoverable: true)
            and tryAutoResume
        end note
    }

    autoRecoverableStopped --> healthy : tryAutoResume [workspaceVisible & budgetOk] / onAutoResumed
    stopped --> healthy : resumeManual / onManualResumed
```

---

## 4. `RelayConnectionMachine` (`fterm-relay-connection`)

Models the workspace's view of the relay client connection. Grouping `unconnected`, `connecting`, `authenticated`, and `reconnecting` under `recoverable` routes any non-auth-failed disconnect to `reconnecting`, while keeping `authFailed` immune to stale transport close events until a fresh `connecting` attempt begins.

```mermaid
stateDiagram-v2
    [*] --> recoverable

    state recoverable {
        [*] --> unconnected
        state unconnected
        state connecting
        state authenticated
        state reconnecting
    }

    recoverable --> reconnecting : connectFailed, disconnected
    recoverable --> connecting : connecting
    recoverable --> authenticated : authAccepted, sessionDirectory
    recoverable --> unconnected : unconnected
    recoverable --> authFailed : authFailed / recordAuthError

    authFailed --> connecting : connecting
    authFailed --> authenticated : authAccepted, sessionDirectory
    authFailed --> unconnected : unconnected
    authFailed --> authFailed : authFailed / onRepeatAuthFailed

    note right of authFailed
        Ignores stale connectFailed
        and disconnected events
    end note
```

---

## 5. `WorkspaceLifecycleMachine` (`fterm-workspace-lifecycle`)

Coordinates workspace startup (`unstarted -> running`) and desktop startup window geometry restoration (`geometryIdle <-> applyingStartupGeometry`) as orthogonal regions under `alive`, because desktop launch invokes `applyStartupWindowGeometry()` before or concurrently with `start()`. Transitioning `alive -> disposed` exits both regions and triggers `onDispose` exactly once.

```mermaid
stateDiagram-v2
    [*] --> alive

    state alive {
        state startup {
            [*] --> unstarted
            unstarted --> running : start
        }
        --
        state geometry {
            [*] --> geometryIdle
            geometryIdle --> applyingStartupGeometry : beginStartupGeometry
            applyingStartupGeometry --> geometryIdle : endStartupGeometry
        }
    }

    alive --> disposed : dispose
    disposed --> [*]

    note right of disposed
        BasicBlueprint.terminate
        onTerminated invokes onDispose once
        from either unstarted or running
    end note
```
