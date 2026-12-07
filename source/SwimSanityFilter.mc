import Toybox.Lang;
import Toybox.Math;

//! Phantom-lap filter for Garmin pool swimming.
//!
//! Evaluates every incoming native lap event through a two-state machine
//! (STATE_SWIMMING / STATE_PENDING_MERGE) using:
//!   1. Hard minimum single-lap floor (28s for 50m pool, 14s for 25m pool)
//!   2. Rolling 4-lap median baseline + 0.62 relative drop gate (protected against
//!      slow/outlier durations AND Garmin's staggered post-turn confirmation delay)
//!   3. Heart rate delta confirmation (+8 bpm peak over prior lap avg, or post-rest)
//!   4. Mid-lane split merge/absorb, 2-lap overflow recovery (>= 1.50x median),
//!      stop-button pending flush, and < 10s wall double-tap glitch discard.
class SwimSanityFilter {

    // -------------------------------------------------------------------------
    // Pool & Filter Configuration Constants
    // -------------------------------------------------------------------------

    //! Pool length in meters (50m Olympic default; change to 25 for short-course).
    public static const POOL_LENGTH_METERS as Number = 50;

    //! Hard minimum valid single-lap durations (seconds) by pool length.
    public static const MIN_VALID_LAP_SEC_50M as Float = 28.0;
    public static const MIN_VALID_LAP_SEC_25M as Float = 14.0;

    //! Upper outlier ceiling for rolling median updates (prevents slow laps or
    //! delayed confirmations from poisoning the baseline median upward).
    public static const MAX_MEDIAN_LAP_SEC_50M as Float = 100.0;
    public static const MAX_MEDIAN_LAP_SEC_25M as Float = 50.0;
    public static const MAX_MEDIAN_OUTLIER_RATIO as Float = 1.45;

    //! Rolling window size for baseline median lap duration.
    public static const ROLLING_WINDOW_SIZE as Number = 4;

    //! Relative drop ratio threshold: laps faster than 62% of rolling median are suspicious.
    //! Catches true half-lap splits (~40-55% of median) while tolerating natural Garmin
    //! turn-confirmation jitter.
    public static const RELATIVE_DROP_RATIO as Float = 0.62;

    //! Maximum delay carry-over credit (seconds) when the prior native lap confirmed late.
    public static const MAX_CONFIRM_DELAY_CREDIT_SEC as Float = 20.0;

    //! If a pending duration + next duration >= 1.50x median (and both >= hard floor),
    //! they were two real laps rather than a mid-lane split -> recover both (+2).
    public static const MULTI_LAP_RECOVERY_RATIO as Float = 1.50;

    //! Minimum peak HR increase (bpm) above prior lap average to confirm a legitimate sprint.
    public static const HR_SPRINT_DELTA_BPM as Float = 8.0;

    //! Wall double-tap glitch rejection window (seconds) immediately after a committed lap.
    public static const DOUBLE_TAP_GLITCH_SEC as Float = 10.0;

    // -------------------------------------------------------------------------
    // State Machine & Evaluation Result Constants
    // -------------------------------------------------------------------------

    public static const STATE_SWIMMING as Number = 0;
    public static const STATE_PENDING_MERGE as Number = 1;

    public static const RESULT_ACCEPTED as Number = 0;
    public static const RESULT_MERGED_ACCEPTED as Number = 1;
    public static const RESULT_PENDING_MERGE as Number = 2;
    public static const RESULT_DISCARDED_DOUBLE_TAP as Number = 3;
    public static const RESULT_IGNORED_PAUSED as Number = 4;
    public static const RESULT_RECOVERED_TWO_LAPS as Number = 5;

    // -------------------------------------------------------------------------
    // Instance State
    // -------------------------------------------------------------------------

    private var _poolLengthMeters as Number;
    private var _minValidLapSec as Float;
    private var _maxMedianLapSec as Float;

    private var _state as Number;
    private var _validLaps as Number;
    private var _nativeLapCount as Number;
    private var _filteredPhantomCount as Number;
    private var _firstNativeLapSec as Float;

    private var _recentLapDurations as Array<Float>;
    private var _pendingDurationSec as Float;
    private var _lastDelayCreditSec as Float;

    private var _lapHrSum as Number;
    private var _lapHrCount as Number;
    private var _lapPeakHR as Number;
    private var _prevLapAvgHR as Float?;

    private var _isPaused as Boolean;
    private var _isPostRestLap as Boolean;
    private var _justCommittedValidLap as Boolean;
    private var _discardedSinceCommitSec as Float;

    public function initialize(poolLengthMeters as Number) {
        _poolLengthMeters = poolLengthMeters;
        _minValidLapSec = SwimSanityFilter.minValidLapForPoolLength(poolLengthMeters);
        _maxMedianLapSec = SwimSanityFilter.maxMedianLapForPoolLength(poolLengthMeters);

        _state = STATE_SWIMMING;
        _validLaps = 0;
        _nativeLapCount = 0;
        _filteredPhantomCount = 0;
        _firstNativeLapSec = 0.0;

        _recentLapDurations = [] as Array<Float>;
        _pendingDurationSec = 0.0;
        _lastDelayCreditSec = 0.0;

        _lapHrSum = 0;
        _lapHrCount = 0;
        _lapPeakHR = 0;
        _prevLapAvgHR = null;

        _isPaused = false;
        _isPostRestLap = false;
        _justCommittedValidLap = false;
        _discardedSinceCommitSec = 0.0;
    }

    public function reset() as Void {
        _state = STATE_SWIMMING;
        _validLaps = 0;
        _nativeLapCount = 0;
        _filteredPhantomCount = 0;
        _firstNativeLapSec = 0.0;

        _recentLapDurations = [] as Array<Float>;
        _pendingDurationSec = 0.0;
        _lastDelayCreditSec = 0.0;

        _lapHrSum = 0;
        _lapHrCount = 0;
        _lapPeakHR = 0;
        _prevLapAvgHR = null;

        _isPaused = false;
        _isPostRestLap = false;
        _justCommittedValidLap = false;
        _discardedSinceCommitSec = 0.0;
    }

    // -------------------------------------------------------------------------
    // Pure, Unit-Testable Static Helper Methods
    // -------------------------------------------------------------------------

    public static function minValidLapForPoolLength(poolLengthMeters as Number) as Float {
        if (poolLengthMeters <= 25) {
            return MIN_VALID_LAP_SEC_25M;
        }
        return MIN_VALID_LAP_SEC_50M;
    }

    public static function maxMedianLapForPoolLength(poolLengthMeters as Number) as Float {
        if (poolLengthMeters <= 25) {
            return MAX_MEDIAN_LAP_SEC_25M;
        }
        return MAX_MEDIAN_LAP_SEC_50M;
    }

    //! Computes the median of a non-empty Float array without mutating the input array.
    public static function computeMedian(values as Array<Float>) as Float? {
        var n = values.size();
        if (n == 0) {
            return null;
        }

        var sorted = [] as Array<Float>;
        for (var i = 0; i < n; i++) {
            sorted.add(values[i]);
        }

        for (var i = 1; i < n; i++) {
            var key = sorted[i];
            var j = i - 1;
            while (j >= 0 && sorted[j] > key) {
                sorted[j + 1] = sorted[j];
                j--;
            }
            sorted[j + 1] = key;
        }

        var mid = n / 2;
        if ((n % 2) == 1) {
            return sorted[mid];
        }
        return (sorted[mid - 1] + sorted[mid]) / 2.0;
    }

    //! Calculates average pace in seconds per 100m. Returns 0.0 when distance is zero.
    public static function computePaceSecPer100m(totalActiveSeconds as Float, validDistanceMeters as Number) as Float {
        if (validDistanceMeters <= 0 || totalActiveSeconds <= 0.0) {
            return 0.0;
        }
        return (totalActiveSeconds / validDistanceMeters.toFloat()) * 100.0;
    }

    // -------------------------------------------------------------------------
    // Lifecycle & Sensor Sampling
    // -------------------------------------------------------------------------

    //! Commit a valid final lap if one was sitting in STATE_PENDING_MERGE when the
    //! user pressed Stop/Pause at the wall. Returns true if a lap was committed.
    public function flushPendingOnStop() as Boolean {
        if (_state == STATE_PENDING_MERGE && passesHardFloor(_pendingDurationSec)) {
            var pendingSec = _pendingDurationSec;
            if (_filteredPhantomCount > 0) {
                _filteredPhantomCount -= 1;
            }
            commitValidLap(pendingSec, false, true);
            return true;
        }
        return false;
    }

    public function onPause() as Void {
        _isPaused = true;
        _isPostRestLap = true;
        _state = STATE_SWIMMING;
        _pendingDurationSec = 0.0;
        _lastDelayCreditSec = 0.0;
        _justCommittedValidLap = false;
        _discardedSinceCommitSec = 0.0;
        resetCurrentLapHeartRate();
    }

    public function onResume() as Void {
        _isPaused = false;
        _justCommittedValidLap = false;
        _discardedSinceCommitSec = 0.0;
    }

    //! Record a live heart rate sample (bpm) during the active lap.
    public function recordHeartRateSample(heartRate as Number?) as Void {
        if (_isPaused || heartRate == null || heartRate <= 0) {
            return;
        }
        _lapHrSum += heartRate;
        _lapHrCount += 1;
        if (heartRate > _lapPeakHR) {
            _lapPeakHR = heartRate;
        }
    }

    // -------------------------------------------------------------------------
    // Core Evaluation Helpers (Unit-Testable)
    // -------------------------------------------------------------------------

    //! Check 1a: Hard minimum lap duration floor.
    public function passesHardFloor(durationSec as Float) as Boolean {
        return durationSec >= _minValidLapSec;
    }

    //! Check 1b: Relative drop gate (< 0.62 * rollingMedianSeconds), accounting for
    //! carry-over confirmation delay if the previous native lap arrived late.
    public function isSuspiciouslyFast(durationSec as Float) as Boolean {
        var median = getRollingMedianSeconds();
        if (median == null) {
            return false;
        }
        var effectiveDuration = durationSec + _lastDelayCreditSec;
        return effectiveDuration < (RELATIVE_DROP_RATIO * median);
    }

    //! Check 2: Heart rate delta confirmation for suspiciously fast laps.
    //! Accepted only if lapPeakHR >= (prevLapAvgHR + 8 bpm) OR first lap after pause/rest.
    public function isHeartRateSprintConfirmed() as Boolean {
        if (_isPostRestLap) {
            return true;
        }
        var prevAvgHR = _prevLapAvgHR;
        if (_lapHrCount <= 0 || prevAvgHR == null) {
            return false;
        }
        return _lapPeakHR.toFloat() >= (prevAvgHR + HR_SPRINT_DELTA_BPM);
    }

    // -------------------------------------------------------------------------
    // Native Lap Interception & State Machine
    // -------------------------------------------------------------------------

    //! Intercept and evaluate an incoming native lap event.
    //!
    //! @param lapDurationSec Elapsed active seconds since the previous native lap event.
    //! @return One of RESULT_ACCEPTED, RESULT_MERGED_ACCEPTED, RESULT_PENDING_MERGE,
    //!         RESULT_DISCARDED_DOUBLE_TAP, RESULT_IGNORED_PAUSED, or RESULT_RECOVERED_TWO_LAPS.
    public function onNativeLapEvent(lapDurationSec as Float) as Number {
        if (_isPaused) {
            return RESULT_IGNORED_PAUSED;
        }

        _nativeLapCount += 1;
        if (_nativeLapCount == 1) {
            _firstNativeLapSec = lapDurationSec;
            // On Garmin Venu 3 (SUB_SPORT_LAP_SWIMMING), the very first 0 -> poolLength
            // elapsedDistance step fires shortly after active swimming starts (~8-15s into
            // Lap 1, counting the length in progress). Accept Lap #1 immediately so we never
            // fall permanently 1 lap behind; only seed the rolling median if it cleared the
            // full single-lap floor (>= 28s for 50m / >= 14s for 25m).
            var seedMedian = passesHardFloor(lapDurationSec);
            commitValidLap(lapDurationSec, seedMedian, seedMedian);
            return RESULT_ACCEPTED;
        }

        // Wall Double-Tap Glitch Rejection:
        // Discard any lap event firing < 10s immediately after a just-committed valid lap.
        if (_state == STATE_SWIMMING && _justCommittedValidLap) {
            if ((_discardedSinceCommitSec + lapDurationSec) < DOUBLE_TAP_GLITCH_SEC) {
                _discardedSinceCommitSec += lapDurationSec;
                _filteredPhantomCount += 1;
                return RESULT_DISCARDED_DOUBLE_TAP;
            }
            _justCommittedValidLap = false;
            _discardedSinceCommitSec = 0.0;
        }

        var wasPendingMerge = (_state == STATE_PENDING_MERGE);
        var candidateDuration = wasPendingMerge ? (_pendingDurationSec + lapDurationSec) : lapDurationSec;

        // Two-Lap Overflow Recovery:
        // If a pending event and the new event BOTH clear the hard floor and their combined
        // duration is >= 1.50x rolling median, they were two separate real laps (e.g., due
        // to delayed native confirmation), not a single mid-lane split.
        if (wasPendingMerge && passesHardFloor(_pendingDurationSec) && passesHardFloor(lapDurationSec)) {
            var median = getRollingMedianSeconds();
            if (median != null && candidateDuration >= (median * MULTI_LAP_RECOVERY_RATIO)) {
                var avgEach = candidateDuration / 2.0;
                if (_filteredPhantomCount > 0) {
                    _filteredPhantomCount -= 1;
                }
                commitValidLap(avgEach, true, true);
                commitValidLap(avgEach, false, true);
                return RESULT_RECOVERED_TWO_LAPS;
            }
        }

        if (evaluateCandidateLap(candidateDuration)) {
            commitValidLap(candidateDuration, true, true);
            return wasPendingMerge ? RESULT_MERGED_ACCEPTED : RESULT_ACCEPTED;
        }

        // Mid-Lane Split -> Enter or stay in STATE_PENDING_MERGE.
        // Do not increment validLaps; preserve lap HR stats across the split.
        _state = STATE_PENDING_MERGE;
        _pendingDurationSec = candidateDuration;
        _lastDelayCreditSec = 0.0;
        _filteredPhantomCount += 1;
        return RESULT_PENDING_MERGE;
    }

    private function evaluateCandidateLap(candidateDuration as Float) as Boolean {
        if (!passesHardFloor(candidateDuration)) {
            return false;
        }

        if (isSuspiciouslyFast(candidateDuration)) {
            if (!isHeartRateSprintConfirmed()) {
                return false;
            }
        }

        return true;
    }

    //! Commits a single validated lap, tracks any late-confirmation carry-over credit,
    //! and optionally updates the rolling median (ignoring slow outliers and short Lap #1 lock-ons).
    private function commitValidLap(
        durationSec as Float,
        updateDelayCredit as Boolean,
        allowMedianUpdate as Boolean
    ) as Void {
        var prevMedian = getRollingMedianSeconds();

        _validLaps += 1;
        _state = STATE_SWIMMING;
        _pendingDurationSec = 0.0;
        _isPostRestLap = false;
        _justCommittedValidLap = true;
        _discardedSinceCommitSec = 0.0;

        // If Garmin reported this lap later than usual, carry that excess forward once
        // so the immediately following lap (which looks proportionally shorter) is not
        // falsely rejected as a phantom split.
        _lastDelayCreditSec = 0.0;
        if (updateDelayCredit && prevMedian != null && durationSec > prevMedian) {
            var excess = durationSec - prevMedian;
            if (excess > MAX_CONFIRM_DELAY_CREDIT_SEC) {
                excess = MAX_CONFIRM_DELAY_CREDIT_SEC;
            }
            _lastDelayCreditSec = excess;
        }

        // Protect rolling median from slow outliers and short initial active-length lock-ons
        var shouldUpdateMedian = allowMedianUpdate && (durationSec <= _maxMedianLapSec);
        if (shouldUpdateMedian && prevMedian != null) {
            if (durationSec > (prevMedian * MAX_MEDIAN_OUTLIER_RATIO)) {
                shouldUpdateMedian = false;
            }
        }
        if (shouldUpdateMedian) {
            pushRollingDuration(durationSec);
        }

        var lapAvgHR = getCurrentLapAvgHR();
        if (lapAvgHR != null) {
            _prevLapAvgHR = lapAvgHR;
        }
        resetCurrentLapHeartRate();
    }

    private function pushRollingDuration(durationSec as Float) as Void {
        if (_recentLapDurations.size() >= ROLLING_WINDOW_SIZE) {
            var trimmed = [] as Array<Float>;
            for (var i = 1; i < ROLLING_WINDOW_SIZE; i++) {
                trimmed.add(_recentLapDurations[i]);
            }
            trimmed.add(durationSec);
            _recentLapDurations = trimmed;
        } else {
            _recentLapDurations.add(durationSec);
        }
    }

    private function resetCurrentLapHeartRate() as Void {
        _lapHrSum = 0;
        _lapHrCount = 0;
        _lapPeakHR = 0;
    }

    // -------------------------------------------------------------------------
    // Manual Lap Overrides (Bottom-Right Button / Menu)
    // -------------------------------------------------------------------------

    public function addManualLap() as Number {
        _validLaps += 1;
        _state = STATE_SWIMMING;
        _pendingDurationSec = 0.0;
        _lastDelayCreditSec = 0.0;
        _isPostRestLap = false;
        _justCommittedValidLap = false;
        _discardedSinceCommitSec = 0.0;
        return _validLaps;
    }

    public function removeManualLap() as Number {
        if (_validLaps > 0) {
            _validLaps -= 1;
        }
        return _validLaps;
    }

    // -------------------------------------------------------------------------
    // Public Getters
    // -------------------------------------------------------------------------

    public function getValidLaps() as Number {
        return _validLaps;
    }

    public function getNativeLapCount() as Number {
        return _nativeLapCount;
    }

    public function getFirstNativeLapSeconds() as Float {
        return _firstNativeLapSec;
    }

    public function getValidDistanceMeters() as Number {
        return _validLaps * _poolLengthMeters;
    }

    public function getAveragePaceSecPer100m(totalActiveSeconds as Float) as Float {
        return SwimSanityFilter.computePaceSecPer100m(totalActiveSeconds, getValidDistanceMeters());
    }

    public function getRollingMedianSeconds() as Float? {
        return SwimSanityFilter.computeMedian(_recentLapDurations);
    }

    public function getState() as Number {
        return _state;
    }

    public function getPendingDurationSeconds() as Float {
        return _pendingDurationSec;
    }

    public function getCurrentLapAvgHR() as Float? {
        if (_lapHrCount <= 0) {
            return null;
        }
        return _lapHrSum.toFloat() / _lapHrCount.toFloat();
    }

    public function getCurrentLapPeakHR() as Number? {
        if (_lapHrCount <= 0) {
            return null;
        }
        return _lapPeakHR;
    }

    public function getPrevLapAvgHR() as Float? {
        return _prevLapAvgHR;
    }

    public function getPoolLengthMeters() as Number {
        return _poolLengthMeters;
    }

    public function getMinValidLapSeconds() as Float {
        return _minValidLapSec;
    }

    public function isPaused() as Boolean {
        return _isPaused;
    }

    public function isPostRestLap() as Boolean {
        return _isPostRestLap;
    }

    public function getFilteredPhantomCount() as Number {
        return _filteredPhantomCount;
    }
}
