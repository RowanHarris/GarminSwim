import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Application;
import Toybox.Attention;
import Toybox.FitContributor;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

//! Main entry point and session controller for CleanSwim (Venu 3 Pool Swim Watch App).
//!
//! Designed for zero interference with Garmin's native pool-swimming IMU engine:
//!   - Uses ActivityRecording.Session (SPORT_SWIMMING / SUB_SPORT_LAP_SWIMMING)
//!     without opening extra Toybox.Sensor / magnetometer listeners
//!   - Polls Activity.getActivityInfo() at a lightweight 1 Hz cadence
//!   - Writes FitContributor session fields only on state/lap changes (never every tick)
//!   - Suppresses automatic mid-swim lap vibrations so the motor cannot inject G-spikes
//!     into the accelerometer during wall push-offs
class SwimApp extends Application.AppBase {

    public static const SESSION_READY as Number = 0;
    public static const SESSION_ACTIVE as Number = 1;
    public static const SESSION_PAUSED as Number = 2;

    // Developer FIT field IDs matching resources/fitcontributions/fitContributions.xml
    private static const FIT_FIELD_CLEAN_DISTANCE_ID as Number = 0;
    private static const FIT_FIELD_CLEAN_LAPS_ID as Number = 1;
    private static const FIT_FIELD_CLEAN_AVG_PACE_ID as Number = 2;
    private static const FIT_FIELD_NATIVE_LAPS_ID as Number = 3;

    // Lightweight 1 Hz cadence matching native Garmin Pool Swim display updates
    private static const POLL_INTERVAL_MS as Number = 1000;

    private var _filter as SwimSanityFilter;
    private var _session as ActivityRecording.Session?;
    private var _sessionState as Number;

    private var _fitCleanDistance as FitContributor.Field?;
    private var _fitCleanLaps as FitContributor.Field?;
    private var _fitCleanAvgPace as FitContributor.Field?;
    private var _fitNativeLaps as FitContributor.Field?;

    private var _pollTimer as Timer.Timer?;
    private var _lastNativeDistanceMeters as Float;
    private var _lastNativeLapActiveMs as Number;
    private var _activeElapsedMs as Number;
    private var _lastTickSystemMs as Number?;

    public function initialize() {
        AppBase.initialize();
        _filter = new SwimSanityFilter(SwimSanityFilter.POOL_LENGTH_METERS);
        _session = null;
        _sessionState = SESSION_READY;

        _fitCleanDistance = null;
        _fitCleanLaps = null;
        _fitCleanAvgPace = null;
        _fitNativeLaps = null;

        _pollTimer = null;
        _lastNativeDistanceMeters = 0.0;
        _lastNativeLapActiveMs = 0;
        _activeElapsedMs = 0;
        _lastTickSystemMs = null;
    }

    public function onStart(state as Dictionary?) as Void {
        var pollTimer = new Timer.Timer();
        pollTimer.start(method(:onPollTimer), POLL_INTERVAL_MS, true);
        _pollTimer = pollTimer;
    }

    public function onStop(state as Dictionary?) as Void {
        var pollTimer = _pollTimer;
        if (pollTimer != null) {
            pollTimer.stop();
            _pollTimer = null;
        }

        // Ensure an active recording session is cleanly stopped if the OS terminates the app
        var session = _session;
        if (session != null && session.isRecording()) {
            syncFitFields();
            session.stop();
        }
    }

    public function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var view = new SwimView(self);
        var delegate = new SwimDelegate(self);
        return [view, delegate];
    }

    // -------------------------------------------------------------------------
    // Lightweight 1 Hz Polling Callback
    // -------------------------------------------------------------------------

    public function onPollTimer() as Void {
        if (_sessionState != SESSION_ACTIVE) {
            return;
        }

        var actInfo = Activity.getActivityInfo();
        updateActiveElapsedMs(actInfo);

        // 1. Sample Heart Rate passively from Activity.Info (zero extra Sensor API load)
        if (actInfo != null && actInfo.currentHeartRate != null) {
            _filter.recordHeartRateSample(actInfo.currentHeartRate);
        }

        // 2. Intercept native lap-swimming engine lap completions via elapsedDistance deltas
        if (actInfo != null && actInfo.elapsedDistance != null) {
            var nativeDist = actInfo.elapsedDistance as Float;
            var deltaDist = nativeDist - _lastNativeDistanceMeters;
            var poolLen = _filter.getPoolLengthMeters().toFloat();

            if (deltaDist >= (poolLen * 0.5)) {
                var lapCount = Math.round(deltaDist / poolLen).toNumber();
                if (lapCount < 1) {
                    lapCount = 1;
                }

                var elapsedSinceLastLapMs = _activeElapsedMs - _lastNativeLapActiveMs;
                if (elapsedSinceLastLapMs < 0) {
                    elapsedSinceLastLapMs = 0;
                }
                var perLapDurationSec = (elapsedSinceLastLapMs.toFloat() / 1000.0) / lapCount.toFloat();

                _lastNativeDistanceMeters = nativeDist;
                _lastNativeLapActiveMs = _activeElapsedMs;

                for (var i = 0; i < lapCount; i++) {
                    _filter.onNativeLapEvent(perLapDurationSec);
                }

                // Update FIT summary fields only when a native length event actually arrived
                syncFitFields();
            }
        }

        WatchUi.requestUpdate();
    }

    // -------------------------------------------------------------------------
    // Session Lifecycle Controls (Driven by Physical Buttons)
    // -------------------------------------------------------------------------

    public function startSession() as Void {
        if (_sessionState != SESSION_READY) {
            return;
        }

        _filter.reset();
        _lastNativeDistanceMeters = 0.0;
        _lastNativeLapActiveMs = 0;
        _activeElapsedMs = 0;
        _lastTickSystemMs = System.getTimer();

        var session = ActivityRecording.createSession({
            :name => "Pool Swim",
            :sport => Activity.SPORT_SWIMMING,
            :subSport => Activity.SUB_SPORT_LAP_SWIMMING,
            :poolLength => SwimSanityFilter.POOL_LENGTH_METERS.toFloat()
        });

        _fitCleanDistance = session.createField(
            "clean_distance",
            FIT_FIELD_CLEAN_DISTANCE_ID,
            FitContributor.DATA_TYPE_UINT32,
            {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "m"
            }
        );

        _fitCleanLaps = session.createField(
            "clean_laps",
            FIT_FIELD_CLEAN_LAPS_ID,
            FitContributor.DATA_TYPE_UINT16,
            {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "laps"
            }
        );

        _fitCleanAvgPace = session.createField(
            "clean_avg_pace",
            FIT_FIELD_CLEAN_AVG_PACE_ID,
            FitContributor.DATA_TYPE_FLOAT,
            {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "s/100m"
            }
        );

        _fitNativeLaps = session.createField(
            "native_laps",
            FIT_FIELD_NATIVE_LAPS_ID,
            FitContributor.DATA_TYPE_UINT16,
            {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "laps"
            }
        );

        _session = session;
        syncFitFields();

        session.start();
        _sessionState = SESSION_ACTIVE;

        vibrateShort();
        WatchUi.requestUpdate();
    }

    public function pauseSession() as Void {
        if (_sessionState != SESSION_ACTIVE) {
            return;
        }

        updateActiveElapsedMs(Activity.getActivityInfo());
        _lastTickSystemMs = null;

        var session = _session;
        if (session != null && session.isRecording()) {
            session.stop();
        }

        _filter.onPause();
        _sessionState = SESSION_PAUSED;
        syncFitFields();

        vibrateDouble();
        WatchUi.requestUpdate();
    }

    public function resumeSession() as Void {
        if (_sessionState != SESSION_PAUSED) {
            return;
        }

        var actInfo = Activity.getActivityInfo();
        if (actInfo != null && actInfo.elapsedDistance != null) {
            _lastNativeDistanceMeters = actInfo.elapsedDistance as Float;
        }
        _lastNativeLapActiveMs = _activeElapsedMs;
        _lastTickSystemMs = System.getTimer();

        var session = _session;
        if (session != null && !session.isRecording()) {
            session.start();
        }

        _filter.onResume();
        _sessionState = SESSION_ACTIVE;

        vibrateShort();
        WatchUi.requestUpdate();
    }

    public function saveAndExit() as Void {
        syncFitFields();

        var session = _session;
        if (session != null) {
            if (session.isRecording()) {
                session.stop();
            }
            session.save();
            _session = null;
        }

        _sessionState = SESSION_READY;
        System.exit();
    }

    public function discardAndExit() as Void {
        var session = _session;
        if (session != null) {
            if (session.isRecording()) {
                session.stop();
            }
            session.discard();
            _session = null;
        }

        _sessionState = SESSION_READY;
        System.exit();
    }

    //! Manual +1 valid lap override (Bottom-Right short press).
    public function manualAddLap() as Void {
        if (_sessionState == SESSION_READY) {
            return;
        }

        _filter.addManualLap();
        _lastNativeLapActiveMs = _activeElapsedMs;
        syncFitFields();

        vibrateShort();
        WatchUi.requestUpdate();
    }

    //! Manual -1 valid lap override (Bottom-Right long press or Pause menu option).
    public function manualRemoveLap() as Void {
        if (_sessionState == SESSION_READY) {
            return;
        }

        _filter.removeManualLap();
        syncFitFields();

        vibrateDouble();
        WatchUi.requestUpdate();
    }

    // -------------------------------------------------------------------------
    // Public State Accessors (Used by SwimView & SwimDelegate)
    // -------------------------------------------------------------------------

    public function getSessionState() as Number {
        return _sessionState;
    }

    public function getFilter() as SwimSanityFilter {
        return _filter;
    }

    public function getValidDistanceMeters() as Number {
        return _filter.getValidDistanceMeters();
    }

    public function getActiveElapsedSeconds() as Float {
        return _activeElapsedMs.toFloat() / 1000.0;
    }

    public function getAveragePaceSecPer100m() as Float {
        return _filter.getAveragePaceSecPer100m(getActiveElapsedSeconds());
    }

    // -------------------------------------------------------------------------
    // Internal Helpers
    // -------------------------------------------------------------------------

    private function updateActiveElapsedMs(actInfo as Activity.Info?) as Void {
        var nowMs = System.getTimer();
        var prevTick = _lastTickSystemMs;

        if (actInfo != null && actInfo.timerTime != null) {
            var nativeTimerMs = actInfo.timerTime as Number;
            if (nativeTimerMs >= _activeElapsedMs) {
                _activeElapsedMs = nativeTimerMs;
                _lastTickSystemMs = nowMs;
                return;
            }
        }

        if (prevTick != null) {
            var delta = nowMs - prevTick;
            if (delta > 0 && delta < 10000) {
                _activeElapsedMs += delta;
            }
        }
        _lastTickSystemMs = nowMs;
    }

    //! Push latest cleaned session totals into the FitContributor MESG_TYPE_SESSION fields.
    private function syncFitFields() as Void {
        var cleanDist = _filter.getValidDistanceMeters();
        var cleanLaps = _filter.getValidLaps();
        var cleanAvgPace = _filter.getAveragePaceSecPer100m(getActiveElapsedSeconds());
        var nativeLaps = _filter.getNativeLapCount();

        var fDist = _fitCleanDistance;
        if (fDist != null) {
            fDist.setData(cleanDist);
        }

        var fLaps = _fitCleanLaps;
        if (fLaps != null) {
            fLaps.setData(cleanLaps);
        }

        var fPace = _fitCleanAvgPace;
        if (fPace != null) {
            fPace.setData(cleanAvgPace);
        }

        var fNative = _fitNativeLaps;
        if (fNative != null) {
            fNative.setData(nativeLaps);
        }
    }

    private function vibrateShort() as Void {
        var vibe = [new Attention.VibeProfile(75, 120)] as Array<Attention.VibeProfile>;
        Attention.vibrate(vibe);
    }

    private function vibrateDouble() as Void {
        var vibe = [
            new Attention.VibeProfile(75, 90),
            new Attention.VibeProfile(0, 80),
            new Attention.VibeProfile(75, 120)
        ] as Array<Attention.VibeProfile>;
        Attention.vibrate(vibe);
    }
}
