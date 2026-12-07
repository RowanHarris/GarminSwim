import Toybox.Lang;
import Toybox.Test;

//! Connect IQ unit tests for SwimSanityFilter and SwimView formatting helpers.
(:test)
class SwimSanityFilterTest {

    private static function assertFloatNear(
        actual as Float?,
        expected as Float,
        epsilon as Float,
        message as String
    ) as Void {
        Test.assertMessage(actual != null, message + " (was null)");
        if (actual != null) {
            var diff = actual - expected;
            if (diff < 0.0) {
                diff = -diff;
            }
            Test.assertMessage(
                diff <= epsilon,
                message + " (expected=" + expected.toString() + ", actual=" + actual.toString() + ")"
            );
        }
    }

    (:test)
    public static function testRollingMedianWindowAndOutlierGuard(logger as Test.Logger) as Boolean {
        logger.debug("Testing median helper, 4-lap sliding baseline window, and slow-outlier protection");

        Test.assert(SwimSanityFilter.computeMedian([] as Array<Float>) == null);
        assertFloatNear(SwimSanityFilter.computeMedian([50.0] as Array<Float>), 50.0, 0.01, "1-element median");
        assertFloatNear(SwimSanityFilter.computeMedian([50.0, 54.0] as Array<Float>), 52.0, 0.01, "2-element median");
        assertFloatNear(SwimSanityFilter.computeMedian([54.0, 48.0, 50.0] as Array<Float>), 50.0, 0.01, "3-element median");
        assertFloatNear(SwimSanityFilter.computeMedian([54.0, 48.0, 52.0, 50.0] as Array<Float>), 51.0, 0.01, "4-element median");

        var filter = new SwimSanityFilter(50);
        var durations = [40.0, 50.0, 52.0, 54.0, 56.0] as Array<Float>;
        for (var i = 0; i < durations.size(); i++) {
            filter.recordHeartRateSample(128);
            Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter.onNativeLapEvent(durations[i]));
        }

        assertFloatNear(filter.getRollingMedianSeconds(), 53.0, 0.01, "5th lap evicts 1st lap from rolling median");
        Test.assertEqual(5, filter.getValidLaps());
        Test.assertEqual(5, filter.getNativeLapCount());

        // Slow 140s outlier commits +1 lap WITHOUT poisoning median
        filter.recordHeartRateSample(122);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter.onNativeLapEvent(140.0));
        Test.assertEqual(6, filter.getValidLaps());
        assertFloatNear(filter.getRollingMedianSeconds(), 53.0, 0.01, "Slow 140s outlier must not poison rolling median");

        // Next normal 54s lap is immediately accepted
        filter.recordHeartRateSample(126);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter.onNativeLapEvent(54.0));
        Test.assertEqual(7, filter.getValidLaps());

        return true;
    }

    (:test)
    public static function testHardFloor50mAnd25mPools(logger as Test.Logger) as Boolean {
        logger.debug("Testing Lap #1 startup lock-on acceptance and hard minimum lap floor on subsequent laps");

        // Lap #1 active-length lock-on (10s) is accepted immediately without seeding rolling median
        var filter50 = new SwimSanityFilter(50);
        assertFloatNear(filter50.getMinValidLapSeconds(), 28.0, 0.01, "50m min floor is 28s");
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter50.onNativeLapEvent(10.0));
        Test.assertEqual(1, filter50.getValidLaps());
        Test.assert(filter50.getRollingMedianSeconds() == null);
        assertFloatNear(filter50.getFirstNativeLapSeconds(), 10.0, 0.01, "Records first native lap time");

        // Subsequent < 28s split (27.9s) is caught by the 50m hard floor into STATE_PENDING_MERGE
        Test.assertEqual(SwimSanityFilter.RESULT_PENDING_MERGE, filter50.onNativeLapEvent(27.9));
        Test.assertEqual(1, filter50.getValidLaps());

        // 25m pool: Lap #1 accepted, Lap #2 < 14s rejected into pending, >= 14s accepted
        var filter25 = new SwimSanityFilter(25);
        assertFloatNear(filter25.getMinValidLapSeconds(), 14.0, 0.01, "25m min floor is 14s");
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter25.onNativeLapEvent(20.0));
        Test.assertEqual(SwimSanityFilter.RESULT_PENDING_MERGE, filter25.onNativeLapEvent(13.9));
        Test.assertEqual(1, filter25.getValidLaps());

        var filter25Ok = new SwimSanityFilter(25);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter25Ok.onNativeLapEvent(20.0));
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter25Ok.onNativeLapEvent(14.0));
        Test.assertEqual(2, filter25Ok.getValidLaps());
        Test.assertEqual(50, filter25Ok.getValidDistanceMeters());

        // Full Venu 3 1,000m swim with 10s Lap #1 lock-on + 19 normal laps -> 20/20 = 1,000m!
        var venu3Swim = new SwimSanityFilter(50);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, venu3Swim.onNativeLapEvent(10.0));
        for (var i = 0; i < 19; i++) {
            venu3Swim.recordHeartRateSample(123);
            Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, venu3Swim.onNativeLapEvent(58.0));
        }
        Test.assertEqual(20, venu3Swim.getNativeLapCount());
        Test.assertEqual(20, venu3Swim.getValidLaps());
        Test.assertEqual(1000, venu3Swim.getValidDistanceMeters());

        return true;
    }

    (:test)
    public static function testDelayCreditTwoLapRecoveryAndStopFlush(logger as Test.Logger) as Boolean {
        logger.debug("Testing Garmin staggered confirmation delay credit, 2-lap overflow recovery, and stop flush");

        // 1. Staggered Garmin confirmation: 60s baseline, then 75s late confirm -> 36s next lap
        //    Delay credit = +15s -> effective 51s >= 0.62*60 (37.2s) -> accepted immediately!
        var delayFilter = new SwimSanityFilter(50);
        delayFilter.recordHeartRateSample(124);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, delayFilter.onNativeLapEvent(60.0));
        delayFilter.recordHeartRateSample(124);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, delayFilter.onNativeLapEvent(60.0));
        delayFilter.recordHeartRateSample(124);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, delayFilter.onNativeLapEvent(75.0));
        delayFilter.recordHeartRateSample(124);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, delayFilter.onNativeLapEvent(36.0));
        Test.assertEqual(4, delayFilter.getValidLaps());

        // 2. Two-lap overflow recovery: 60s baseline, flat-HR 34s pending (< 37.2s) followed by 60s
        //    Combined 94s >= 1.50 * 60s (90s) and both >= 28s -> recovers BOTH laps (+2)!
        var recoverFilter = new SwimSanityFilter(50);
        recoverFilter.recordHeartRateSample(124);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, recoverFilter.onNativeLapEvent(60.0));
        recoverFilter.recordHeartRateSample(124);
        Test.assertEqual(SwimSanityFilter.RESULT_PENDING_MERGE, recoverFilter.onNativeLapEvent(34.0));
        recoverFilter.recordHeartRateSample(124);
        Test.assertEqual(SwimSanityFilter.RESULT_RECOVERED_TWO_LAPS, recoverFilter.onNativeLapEvent(60.0));
        Test.assertEqual(3, recoverFilter.getValidLaps());

        // 3. Stop flush: final lap held in pending merge (>= 28s) is committed on Stop/Pause
        var stopFilter = new SwimSanityFilter(50);
        stopFilter.recordHeartRateSample(124);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, stopFilter.onNativeLapEvent(60.0));
        stopFilter.recordHeartRateSample(124);
        Test.assertEqual(SwimSanityFilter.RESULT_PENDING_MERGE, stopFilter.onNativeLapEvent(34.0));
        Test.assertEqual(1, stopFilter.getValidLaps());
        Test.assert(stopFilter.flushPendingOnStop());
        Test.assertEqual(2, stopFilter.getValidLaps());
        Test.assertEqual(100, stopFilter.getValidDistanceMeters());

        return true;
    }

    (:test)
    public static function testMidLaneSplitMergeAndRealSwimReplay(logger as Test.Logger) as Boolean {
        logger.debug("Testing mid-lane split absorption and replaying real 2026-12-03 & 2026-12-02 swims");

        var filter = new SwimSanityFilter(50);
        filter.recordHeartRateSample(135);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter.onNativeLapEvent(55.0));

        // Mid-lane split at 30s (< 0.62 * 55 = 34.1s), flat HR 136 -> pending merge
        filter.recordHeartRateSample(136);
        Test.assertEqual(SwimSanityFilter.RESULT_PENDING_MERGE, filter.onNativeLapEvent(30.0));
        Test.assertEqual(SwimSanityFilter.STATE_PENDING_MERGE, filter.getState());
        Test.assertEqual(1, filter.getValidLaps());

        // Wall turn 25s later -> 30 + 25 = 55s (< 1.50 * 55) -> commits 1 valid lap
        filter.recordHeartRateSample(137);
        Test.assertEqual(SwimSanityFilter.RESULT_MERGED_ACCEPTED, filter.onNativeLapEvent(25.0));
        Test.assertEqual(2, filter.getValidLaps());
        Test.assertEqual(100, filter.getValidDistanceMeters());

        // Replay real 20-lap 1,000m swim from 2026-12-03 -> must accept 20/20 = 1,000m
        var cleanSwim = new SwimSanityFilter(50);
        var native20 = [
            50.2, 54.6, 59.4, 59.5, 60.1, 59.1, 59.4, 59.9, 64.8, 56.3,
            61.8, 60.5, 62.4, 65.3, 56.6, 56.1, 58.8, 62.1, 61.7, 57.3
        ] as Array<Float>;
        for (var i = 0; i < native20.size(); i++) {
            cleanSwim.recordHeartRateSample(123);
            Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, cleanSwim.onNativeLapEvent(native20[i]));
        }
        Test.assertEqual(20, cleanSwim.getValidLaps());
        Test.assertEqual(1000, cleanSwim.getValidDistanceMeters());

        // Replay the 16 half-lap splits from 2026-12-02 (first 439s = ~8 real 50m laps)
        var splitSwim = new SwimSanityFilter(50);
        var splits16 = [
            50.8, 30.8, 23.6, 26.8, 23.5, 26.5, 36.2, 18.8,
            23.0, 43.2, 23.3, 15.2, 19.1, 23.0, 23.4, 31.8
        ] as Array<Float>;
        for (var i = 0; i < splits16.size(); i++) {
            splitSwim.recordHeartRateSample(126);
            splitSwim.onNativeLapEvent(splits16[i]);
        }
        Test.assertEqual(16, splitSwim.getNativeLapCount());
        Test.assert(splitSwim.getValidLaps() >= 8 && splitSwim.getValidLaps() <= 9);

        return true;
    }

    (:test)
    public static function testHeartRateDeltaSprintConfirmation(logger as Test.Logger) as Boolean {
        logger.debug("Testing HR delta confirmation: flat HR phantom rejected, +8 bpm sprint accepted");

        var filter = new SwimSanityFilter(50);
        filter.recordHeartRateSample(135);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter.onNativeLapEvent(55.0));

        // Fast 32s lap (< 0.62 * 55 = 34.1s) with flat HR (136 < 143) -> phantom pending merge
        filter.recordHeartRateSample(136);
        Test.assertEqual(SwimSanityFilter.RESULT_PENDING_MERGE, filter.onNativeLapEvent(32.0));
        Test.assertEqual(1, filter.getValidLaps());

        // Same 32s lap with peak HR spike 144 (>= 135 + 8) -> sprint accepted
        var sprintFilter = new SwimSanityFilter(50);
        sprintFilter.recordHeartRateSample(135);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, sprintFilter.onNativeLapEvent(55.0));
        sprintFilter.recordHeartRateSample(140);
        sprintFilter.recordHeartRateSample(144);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, sprintFilter.onNativeLapEvent(32.0));
        Test.assertEqual(2, sprintFilter.getValidLaps());

        return true;
    }

    (:test)
    public static function testPauseSuspendsAndMarksPostRestLap(logger as Test.Logger) as Boolean {
        logger.debug("Testing pause/resume suspension and post-rest fast lap acceptance");

        var filter = new SwimSanityFilter(50);
        filter.recordHeartRateSample(135);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter.onNativeLapEvent(55.0));

        filter.onPause();
        Test.assert(filter.isPaused());
        Test.assert(filter.isPostRestLap());
        Test.assertEqual(SwimSanityFilter.RESULT_IGNORED_PAUSED, filter.onNativeLapEvent(50.0));
        Test.assertEqual(1, filter.getValidLaps());

        filter.onResume();
        Test.assert(!filter.isPaused());
        filter.recordHeartRateSample(135);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter.onNativeLapEvent(32.0));
        Test.assertEqual(2, filter.getValidLaps());
        Test.assert(!filter.isPostRestLap());

        return true;
    }

    (:test)
    public static function testWallDoubleTapGlitchDiscarded(logger as Test.Logger) as Boolean {
        logger.debug("Testing < 10s wall double-tap glitch discard");

        var filter = new SwimSanityFilter(50);
        filter.recordHeartRateSample(138);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter.onNativeLapEvent(50.0));

        Test.assertEqual(SwimSanityFilter.RESULT_DISCARDED_DOUBLE_TAP, filter.onNativeLapEvent(4.0));
        Test.assertEqual(SwimSanityFilter.STATE_SWIMMING, filter.getState());
        Test.assertEqual(1, filter.getValidLaps());
        assertFloatNear(filter.getPendingDurationSeconds(), 0.0, 0.01, "Double-tap does not pollute pendingDuration");

        filter.recordHeartRateSample(139);
        Test.assertEqual(SwimSanityFilter.RESULT_ACCEPTED, filter.onNativeLapEvent(46.0));
        Test.assertEqual(2, filter.getValidLaps());

        return true;
    }

    (:test)
    public static function testManualOverridesAndFormatters(logger as Test.Logger) as Boolean {
        logger.debug("Testing manual +1/-1 lap overrides, pace math, and SwimView formatters");

        var filter = new SwimSanityFilter(50);
        Test.assertEqual(0, filter.removeManualLap());
        Test.assertEqual(1, filter.addManualLap());
        Test.assertEqual(50, filter.getValidDistanceMeters());
        Test.assertEqual(2, filter.addManualLap());
        Test.assertEqual(100, filter.getValidDistanceMeters());
        Test.assertEqual(1, filter.removeManualLap());
        Test.assertEqual(50, filter.getValidDistanceMeters());

        assertFloatNear(SwimSanityFilter.computePaceSecPer100m(900.0, 500), 180.0, 0.01, "Pace 900s/500m = 180s/100m");
        assertFloatNear(SwimSanityFilter.computePaceSecPer100m(120.0, 0), 0.0, 0.01, "Pace at 0m = 0.0");

        Test.assert(SwimView.formatDistanceNumber(0, true).equals("0"));
        Test.assert(SwimView.formatDistanceNumber(950, true).equals("950"));
        Test.assert(SwimView.formatDistanceNumber(1500, true).equals("1,500"));
        Test.assert(SwimView.formatDistanceNumber(1500, false).equals("1500"));

        Test.assert(SwimView.formatElapsedTime(0.0).equals("00:00"));
        Test.assert(SwimView.formatElapsedTime(125.0).equals("02:05"));
        Test.assert(SwimView.formatElapsedTime(3665.0).equals("01:01:05"));

        Test.assert(SwimView.formatPaceTime(0.0).equals("--:--"));
        Test.assert(SwimView.formatPaceTime(105.0).equals("01:45"));

        return true;
    }
}
