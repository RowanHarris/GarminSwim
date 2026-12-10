import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.WatchUi;

//! Ultra-clean, high-contrast Venu 3 (454x454 AMOLED) display for HIIT Swim.
//!
//! Maximizes legibility through swim goggles by removing horizontal dividers,
//! tightening vertical padding, and auto-fitting Venu 3 scalable vector fonts
//! to the exact circular chord width of the 454x454 display inside onLayout():
//!   - FAST 1/4..4/4 (Active HIIT): Subtle stage label + MASSIVE edge-to-edge Countdown Time only
//!   - REST 1/4..4/4 (Stationary):  Orange bezel ring, subtle stage label, giant 1:1 Countdown, Live HR
//!   - READY / WARM-UP / COOL-DOWN: Subtle stage label, large Distance, hero Elapsed Time, compact Laps
//!   - COMPLETE:                    Orange bezel ring, DONE label, Total Distance, hero Total Time, hint
class HIITSwimView extends WatchUi.View {

    // High-contrast monochrome AMOLED palette (amber ring strictly for non-swimming states)
    private static const COLOR_STOPPED_RING as Number = 0xFFAA00;
    private static const COLOR_UNIT as Number = 0xB8B8B8;

    // Fallback default vector font sizes (auto-fitted to exact device metrics in onLayout)
    private static const DEFAULT_STAGE_LABEL_PX as Number = 30;
    private static const DEFAULT_FAST_COUNTDOWN_PX as Number = 236;
    private static const DEFAULT_FAST_OVERTIME_PX as Number = 192;
    private static const DEFAULT_REST_COUNTDOWN_PX as Number = 212;
    private static const DEFAULT_HR_PX as Number = 112;
    private static const DEFAULT_HR_UNIT_PX as Number = 34;

    private static const DEFAULT_DIST_SHORT_PX as Number = 136;
    private static const DEFAULT_DIST_PX as Number = 124;
    private static const DEFAULT_DIST_LONG_PX as Number = 104;
    private static const DEFAULT_DIST_UNIT_PX as Number = 40;
    private static const DEFAULT_OPEN_TIME_SHORT_PX as Number = 204;
    private static const DEFAULT_OPEN_TIME_LONG_PX as Number = 138;
    private static const DEFAULT_LAPS_PX as Number = 86;
    private static const DEFAULT_LAPS_UNIT_PX as Number = 30;
    private static const DEFAULT_HINT_PX as Number = 24;

    // Yantramanav-Regular exact capHeight / ascender ratio (650 / 939)
    private static const CAP_TO_ASCENT_RATIO as Float = 0.692;

    private var _app as HIITSwimApp;

    private var _fontStageLabel as Graphics.FontType;
    private var _fontFastCountdown as Graphics.FontType;
    private var _fontFastOvertime as Graphics.FontType;
    private var _fontRestCountdown as Graphics.FontType;
    private var _fontHr as Graphics.FontType;
    private var _fontHrUnit as Graphics.FontType;

    private var _fontDistShort as Graphics.FontType;
    private var _fontDist as Graphics.FontType;
    private var _fontDistLong as Graphics.FontType;
    private var _fontDistUnit as Graphics.FontType;
    private var _fontOpenTimeShort as Graphics.FontType;
    private var _fontOpenTimeLong as Graphics.FontType;
    private var _fontLaps as Graphics.FontType;
    private var _fontLapsUnit as Graphics.FontType;
    private var _fontHint as Graphics.FontType;

    private var _usingVectorFonts as Boolean;
    private var _layoutFitted as Boolean;

    // Dynamically computed tight vertical band centers (pixels)
    private var _fastLabelY as Number;
    private var _fastTimeY as Number;

    private var _restLabelY as Number;
    private var _restTimeY as Number;
    private var _restHrY as Number;

    private var _openLabelY as Number;
    private var _openDistY as Number;
    private var _openTimeY as Number;
    private var _openLapsY as Number;
    private var _completeHintY as Number;

    public function initialize(app as HIITSwimApp) {
        View.initialize();
        _app = app;

        _fontStageLabel = Graphics.FONT_SMALL;
        _fontFastCountdown = Graphics.FONT_NUMBER_THAI_HOT;
        _fontFastOvertime = Graphics.FONT_NUMBER_HOT;
        _fontRestCountdown = Graphics.FONT_NUMBER_THAI_HOT;
        _fontHr = Graphics.FONT_NUMBER_HOT;
        _fontHrUnit = Graphics.FONT_SMALL;

        _fontDistShort = Graphics.FONT_NUMBER_THAI_HOT;
        _fontDist = Graphics.FONT_NUMBER_THAI_HOT;
        _fontDistLong = Graphics.FONT_NUMBER_HOT;
        _fontDistUnit = Graphics.FONT_MEDIUM;
        _fontOpenTimeShort = Graphics.FONT_NUMBER_THAI_HOT;
        _fontOpenTimeLong = Graphics.FONT_NUMBER_HOT;
        _fontLaps = Graphics.FONT_NUMBER_MEDIUM;
        _fontLapsUnit = Graphics.FONT_XTINY;
        _fontHint = Graphics.FONT_XTINY;

        _usingVectorFonts = false;
        _layoutFitted = false;

        _fastLabelY = 114;
        _fastTimeY = 227;

        _restLabelY = 122;
        _restTimeY = 219;
        _restHrY = 338;

        _openLabelY = 63;
        _openDistY = 128;
        _openTimeY = 245;
        _openLapsY = 346;
        _completeHintY = 338;

        loadDefaultVectorFonts();
    }

    //! Auto-fits every vector font against real Venu 3 device metrics so every HIIT stage
    //! fills the maximum safe circular chord with tight vertical spacing and zero bezel clipping.
    public function onLayout(dc as Graphics.Dc) as Void {
        if (_layoutFitted) {
            return;
        }
        _layoutFitted = true;

        var width = dc.getWidth();
        var height = dc.getHeight();
        var centerY = height / 2;

        var numFaces = ["YantramanavRegular", "RobotoRegular"] as Array<String>;
        var textFaces = ["RobotoRegular"] as Array<String>;

        // Subtle labels & unit suffixes sized relative to screen height
        var vLabel = loadVectorFont(textFaces, (height * 68) / 1000);
        var vDistUnit = loadVectorFont(textFaces, (height * 88) / 1000);
        var vHrUnit = loadVectorFont(textFaces, (height * 75) / 1000);
        var vLapsUnit = loadVectorFont(textFaces, (height * 66) / 1000);
        var vHint = loadVectorFont(textFaces, (height * 54) / 1000);

        // 1. Active HIIT (STAGE_FAST) — Time-only screen, NO bezel ring (~90% full diameter!)
        var maxFastW = (width * 90) / 100;
        var vFastCountdown = fitVectorFont(dc, numFaces, "88:88", maxFastW, (height * 32) / 100, 276, 104);
        var vFastOvertime = fitVectorFont(dc, numFaces, "+88:88", maxFastW, (height * 28) / 100, 232, 92);

        // 2. Stationary Rest (STAGE_REST) — Orange bezel ring (~84% chord width) + Live HR below
        var maxRestW = (width * 84) / 100;
        var vRestCountdown = fitVectorFont(dc, numFaces, "88:88", maxRestW, (height * 27) / 100, 252, 96);

        var hrBandW = (width * 60) / 100;
        var hrUnitW = (vHrUnit != null) ? (dc.getTextDimensions("bpm", vHrUnit)[0] + 6) : 78;
        var vHr = fitVectorFont(dc, numFaces, "188", hrBandW - hrUnitW, (height * 16) / 100, 160, 64);

        // 3. Open Swim (READY / WARM-UP / COOL-DOWN) & COMPLETE — CleanSwim hero Time + Distance + Laps
        var maxOpenTimeW = (width * 84) / 100;
        var vOpenTimeShort = fitVectorFont(dc, numFaces, "88:88", maxOpenTimeW, (height * 25) / 100, 244, 92);
        var vOpenTimeLong = fitVectorFont(dc, numFaces, "88:88:88", maxOpenTimeW, (height * 23) / 100, 176, 72);

        var distBandW = (width * 62) / 100;
        var distUnitW = (vDistUnit != null) ? (dc.getTextDimensions("m", vDistUnit)[0] + 4) : 34;
        var maxDistDigitsW = distBandW - distUnitW;
        var vDistShort = fitVectorFont(dc, numFaces, "850", maxDistDigitsW, (height * 18) / 100, 188, 76);
        var vDist = fitVectorFont(dc, numFaces, "8,850", maxDistDigitsW, (height * 17) / 100, 172, 72);
        var vDistLong = fitVectorFont(dc, numFaces, "88,850", maxDistDigitsW, (height * 15) / 100, 148, 64);

        var lapsBandW = (width * 56) / 100;
        var lapsUnitW = (vLapsUnit != null) ? (dc.getTextDimensions("LAPS", vLapsUnit)[0] + 6) : 82;
        var vLaps = fitVectorFont(dc, numFaces, "88", lapsBandW - lapsUnitW, (height * 12) / 100, 132, 54);

        if (vLabel != null && vDistUnit != null && vHrUnit != null && vLapsUnit != null && vHint != null &&
            vFastCountdown != null && vFastOvertime != null && vRestCountdown != null && vHr != null &&
            vOpenTimeShort != null && vOpenTimeLong != null &&
            vDistShort != null && vDist != null && vDistLong != null && vLaps != null) {
            _fontStageLabel = vLabel;
            _fontFastCountdown = vFastCountdown;
            _fontFastOvertime = vFastOvertime;
            _fontRestCountdown = vRestCountdown;
            _fontHr = vHr;
            _fontHrUnit = vHrUnit;

            _fontDistShort = vDistShort;
            _fontDist = vDist;
            _fontDistLong = vDistLong;
            _fontDistUnit = vDistUnit;
            _fontOpenTimeShort = vOpenTimeShort;
            _fontOpenTimeLong = vOpenTimeLong;
            _fontLaps = vLaps;
            _fontLapsUnit = vLapsUnit;
            _fontHint = vHint;
            _usingVectorFonts = true;

            var labelInkH = estimateInkHeight(_fontStageLabel);
            var fastInkH = estimateInkHeight(_fontFastCountdown);
            var restInkH = estimateInkHeight(_fontRestCountdown);
            var hrInkH = estimateInkHeight(_fontHr);
            var openTimeInkH = estimateInkHeight(_fontOpenTimeShort);
            var distInkH = estimateInkHeight(_fontDistShort);
            var lapsInkH = estimateInkHeight(_fontLaps);

            // Active HIIT (STAGE_FAST): Giant Time dead-center on equator, subtle label cleanly above
            _fastTimeY = centerY;
            var rawFastLabelY = _fastTimeY - (fastInkH / 2) - 34 - (labelInkH / 2);
            var minFastLabelY = (height * 17) / 100;
            _fastLabelY = (rawFastLabelY < minFastLabelY) ? minFastLabelY : rawFastLabelY;

            // Stationary Rest (STAGE_REST): Hero Countdown near equator, tight label above & HR below
            _restTimeY = centerY - ((height * 18) / 1000);
            var rawRestLabelY = _restTimeY - (restInkH / 2) - 26 - (labelInkH / 2);
            var minRestLabelY = (height * 16) / 100;
            _restLabelY = (rawRestLabelY < minRestLabelY) ? minRestLabelY : rawRestLabelY;

            var rawRestHrY = _restTimeY + (restInkH / 2) + 24 + (hrInkH / 2);
            var maxRestHrY = (height * 77) / 100;
            _restHrY = (rawRestHrY > maxRestHrY) ? maxRestHrY : rawRestHrY;

            // Open Swim & Complete: Hero Time slightly below equator so Distance + Label fit cleanly above
            _openTimeY = centerY + ((height * 38) / 1000);

            var rawOpenDistY = _openTimeY - (openTimeInkH / 2) - 20 - (distInkH / 2);
            var minOpenDistY = (height * 27) / 100;
            _openDistY = (rawOpenDistY < minOpenDistY) ? minOpenDistY : rawOpenDistY;

            var rawOpenLabelY = _openDistY - (distInkH / 2) - 16 - (labelInkH / 2);
            var minOpenLabelY = (height * 13) / 100;
            _openLabelY = (rawOpenLabelY < minOpenLabelY) ? minOpenLabelY : rawOpenLabelY;

            var rawOpenLapsY = _openTimeY + (openTimeInkH / 2) + 18 + (lapsInkH / 2);
            var maxOpenLapsY = (height * 78) / 100;
            _openLapsY = (rawOpenLapsY > maxOpenLapsY) ? maxOpenLapsY : rawOpenLapsY;

            var rawHintY = _openTimeY + (openTimeInkH / 2) + 32;
            var maxHintY = (height * 77) / 100;
            _completeHintY = (rawHintY > maxHintY) ? maxHintY : rawHintY;
        }
    }

    private function loadDefaultVectorFonts() as Void {
        var numFaces = ["YantramanavRegular", "RobotoRegular"] as Array<String>;
        var textFaces = ["RobotoRegular"] as Array<String>;

        var vLabel = loadVectorFont(textFaces, DEFAULT_STAGE_LABEL_PX);
        var vFastCountdown = loadVectorFont(numFaces, DEFAULT_FAST_COUNTDOWN_PX);
        var vFastOvertime = loadVectorFont(numFaces, DEFAULT_FAST_OVERTIME_PX);
        var vRestCountdown = loadVectorFont(numFaces, DEFAULT_REST_COUNTDOWN_PX);
        var vHr = loadVectorFont(numFaces, DEFAULT_HR_PX);
        var vHrUnit = loadVectorFont(textFaces, DEFAULT_HR_UNIT_PX);

        var vDistShort = loadVectorFont(numFaces, DEFAULT_DIST_SHORT_PX);
        var vDist = loadVectorFont(numFaces, DEFAULT_DIST_PX);
        var vDistLong = loadVectorFont(numFaces, DEFAULT_DIST_LONG_PX);
        var vDistUnit = loadVectorFont(textFaces, DEFAULT_DIST_UNIT_PX);
        var vOpenTimeShort = loadVectorFont(numFaces, DEFAULT_OPEN_TIME_SHORT_PX);
        var vOpenTimeLong = loadVectorFont(numFaces, DEFAULT_OPEN_TIME_LONG_PX);
        var vLaps = loadVectorFont(numFaces, DEFAULT_LAPS_PX);
        var vLapsUnit = loadVectorFont(textFaces, DEFAULT_LAPS_UNIT_PX);
        var vHint = loadVectorFont(textFaces, DEFAULT_HINT_PX);

        if (vLabel != null && vFastCountdown != null && vFastOvertime != null &&
            vRestCountdown != null && vHr != null && vHrUnit != null &&
            vDistShort != null && vDist != null && vDistLong != null && vDistUnit != null &&
            vOpenTimeShort != null && vOpenTimeLong != null &&
            vLaps != null && vLapsUnit != null && vHint != null) {
            _fontStageLabel = vLabel;
            _fontFastCountdown = vFastCountdown;
            _fontFastOvertime = vFastOvertime;
            _fontRestCountdown = vRestCountdown;
            _fontHr = vHr;
            _fontHrUnit = vHrUnit;

            _fontDistShort = vDistShort;
            _fontDist = vDist;
            _fontDistLong = vDistLong;
            _fontDistUnit = vDistUnit;
            _fontOpenTimeShort = vOpenTimeShort;
            _fontOpenTimeLong = vOpenTimeLong;
            _fontLaps = vLaps;
            _fontLapsUnit = vLapsUnit;
            _fontHint = vHint;
            _usingVectorFonts = true;
        }
    }

    private function fitVectorFont(
        dc as Graphics.Dc,
        faces as Array<String>,
        sampleText as String,
        maxWidthPx as Number,
        maxInkHeightPx as Number,
        startSizePx as Number,
        minSizePx as Number
    ) as Graphics.VectorFont? {
        var sz = startSizePx;
        while (sz >= minSizePx) {
            var font = loadVectorFont(faces, sz);
            if (font == null) {
                return null;
            }
            var dims = dc.getTextDimensions(sampleText, font);
            var inkH = estimateInkHeight(font);
            if (dims[0] <= maxWidthPx && inkH <= maxInkHeightPx) {
                return font;
            }
            sz -= 4;
        }
        return loadVectorFont(faces, minSizePx);
    }

    private function estimateInkHeight(font as Graphics.FontType) as Number {
        var ascent = Graphics.getFontAscent(font);
        return Math.round(ascent.toFloat() * CAP_TO_ASCENT_RATIO).toNumber();
    }

    private function loadVectorFont(faces as Array<String>, sizePx as Number) as Graphics.VectorFont? {
        var opts = {
            :face => faces,
            :size => sizePx
        } as Graphics.VectorFontOptions;
        return Graphics.getVectorFont(opts);
    }

    public function onUpdate(dc as Graphics.Dc) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        var centerX = width / 2;

        // Pure black AMOLED background
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setAntiAlias(true);

        var engine = _app.getEngine();
        var stage = engine.getStage();

        // Orange bezel ring whenever not actively swimming (Ready, Stationary Rest, Complete)
        if (engine.shouldShowOrangeRing()) {
            drawStatusRing(dc, centerX, height / 2, COLOR_STOPPED_RING, 8);
        }

        if (stage == HIITWorkoutEngine.STAGE_FAST) {
            drawFastScreen(dc, centerX, engine);
        } else if (stage == HIITWorkoutEngine.STAGE_REST) {
            drawRestScreen(dc, centerX, engine);
        } else if (stage == HIITWorkoutEngine.STAGE_COMPLETE) {
            drawCompleteScreen(dc, centerX, engine);
        } else {
            drawOpenSwimScreen(dc, centerX, engine, stage);
        }
    }

    //! Active HIIT (FAST 1/4..4/4): Distraction-free GIANT countdown time dead-center on
    //! the equator with only a subtle dimmed stage header above (no HR, distance, or dividers).
    private function drawFastScreen(
        dc as Graphics.Dc,
        centerX as Number,
        engine as HIITWorkoutEngine
    ) as Void {
        dc.setColor(COLOR_UNIT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            centerX,
            _fastLabelY,
            _fontStageLabel,
            engine.getStageLabel(),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        var countdownSec = engine.getFastCountdownSeconds();
        var countdownStr = HIITSwimView.formatCountdown(countdownSec);
        var countdownFont = (countdownSec < 0.0) ? _fontFastOvertime : _fontFastCountdown;

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            centerX,
            _fastTimeY,
            countdownFont,
            countdownStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    //! Stationary Rest (REST 1/4..4/4): Giant 1:1 countdown tightly paired with live recovery HR.
    private function drawRestScreen(
        dc as Graphics.Dc,
        centerX as Number,
        engine as HIITWorkoutEngine
    ) as Void {
        dc.setColor(COLOR_UNIT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            centerX,
            _restLabelY,
            _fontStageLabel,
            engine.getStageLabel(),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        var countdownStr = HIITSwimView.formatCountdown(engine.getRestRemainingSeconds());
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            centerX,
            _restTimeY,
            _fontRestCountdown,
            countdownStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        var hr = _app.getCurrentHeartRate();
        var hrText = (hr != null) ? hr.format("%d") : "--";
        drawValueWithUnit(
            dc,
            centerX,
            _restHrY,
            hrText,
            _fontHr,
            "bpm",
            _fontHrUnit,
            Graphics.COLOR_WHITE,
            COLOR_UNIT,
            6
        );
    }

    //! Open Swim (READY / WARM-UP / COOL-DOWN): CleanSwim-style tight stack with Distance,
    //! hero Elapsed Time across the equator, and compact Laps below.
    private function drawOpenSwimScreen(
        dc as Graphics.Dc,
        centerX as Number,
        engine as HIITWorkoutEngine,
        stage as Number
    ) as Void {
        dc.setColor(COLOR_UNIT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            centerX,
            _openLabelY,
            _fontStageLabel,
            engine.getStageLabel(),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        var stageLaps = 0;
        var stageSec = 0.0;
        if (stage == HIITWorkoutEngine.STAGE_WARMUP) {
            stageLaps = engine.getWarmupLaps();
            stageSec = engine.getWarmupElapsedSeconds();
        } else if (stage == HIITWorkoutEngine.STAGE_COOLDOWN) {
            stageLaps = engine.getCooldownLaps();
            stageSec = engine.getCooldownElapsedSeconds();
        }

        var stageDist = stageLaps * engine.getPoolLengthMeters();
        var distStr = HIITSwimView.formatDistanceNumber(stageDist, _usingVectorFonts);
        var distFont = pickDistanceFont(stageDist);
        drawValueWithUnit(
            dc,
            centerX,
            _openDistY,
            distStr,
            distFont,
            "m",
            _fontDistUnit,
            Graphics.COLOR_WHITE,
            COLOR_UNIT,
            4
        );

        var timeFont = (stageSec >= 3600.0) ? _fontOpenTimeLong : _fontOpenTimeShort;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            centerX,
            _openTimeY,
            timeFont,
            HIITSwimView.formatElapsedTime(stageSec),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        var lapUnit = (stageLaps == 1) ? "LAP" : "LAPS";
        drawValueWithUnit(
            dc,
            centerX,
            _openLapsY,
            stageLaps.format("%d"),
            _fontLaps,
            lapUnit,
            _fontLapsUnit,
            Graphics.COLOR_WHITE,
            COLOR_UNIT,
            6
        );
    }

    //! Completion summary shown if the user dismisses the Save / Discard menu.
    private function drawCompleteScreen(
        dc as Graphics.Dc,
        centerX as Number,
        engine as HIITWorkoutEngine
    ) as Void {
        dc.setColor(COLOR_UNIT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            centerX,
            _openLabelY,
            _fontStageLabel,
            engine.getStageLabel(),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        var totalDist = engine.getTotalValidDistanceMeters();
        var distStr = HIITSwimView.formatDistanceNumber(totalDist, _usingVectorFonts);
        var distFont = pickDistanceFont(totalDist);
        drawValueWithUnit(
            dc,
            centerX,
            _openDistY,
            distStr,
            distFont,
            "m",
            _fontDistUnit,
            Graphics.COLOR_WHITE,
            COLOR_UNIT,
            4
        );

        var totalSec = engine.getTotalElapsedSeconds();
        var timeFont = (totalSec >= 3600.0) ? _fontOpenTimeLong : _fontOpenTimeShort;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            centerX,
            _openTimeY,
            timeFont,
            HIITSwimView.formatElapsedTime(totalSec),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        dc.setColor(COLOR_UNIT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            centerX,
            _completeHintY,
            _fontHint,
            "TOP: SAVE / DISCARD",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    private function pickDistanceFont(meters as Number) as Graphics.FontType {
        if (meters >= 10000) {
            return _fontDistLong;
        }
        if (meters < 1000) {
            return _fontDistShort;
        }
        return _fontDist;
    }

    private function drawValueWithUnit(
        dc as Graphics.Dc,
        centerX as Number,
        centerY as Number,
        valueText as String,
        valueFont as Graphics.FontType,
        unitText as String,
        unitFont as Graphics.FontType,
        valueColor as Number,
        unitColor as Number,
        gapPx as Number
    ) as Void {
        var valDim = dc.getTextDimensions(valueText, valueFont);
        var unitDim = dc.getTextDimensions(unitText, unitFont);

        var valWidth = valDim[0];
        var valInkH = estimateInkHeight(valueFont);
        var unitWidth = unitDim[0];
        var unitHeight = unitDim[1];

        var totalWidth = valWidth + gapPx + unitWidth;
        var startX = centerX - (totalWidth / 2);

        dc.setColor(valueColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            startX,
            centerY,
            valueFont,
            valueText,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER
        );

        // Sit unit cleanly near the numeric baseline so it doesn't float mid-height
        var unitOffsetY = (valInkH - unitHeight) / 2;
        if (unitOffsetY < 0) {
            unitOffsetY = 0;
        }
        dc.setColor(unitColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            startX + valWidth + gapPx,
            centerY + unitOffsetY,
            unitFont,
            unitText,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    private function drawStatusRing(
        dc as Graphics.Dc,
        centerX as Number,
        centerY as Number,
        color as Number,
        penWidth as Number
    ) as Void {
        var radius = centerX - (penWidth / 2) - 2;
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(penWidth);
        dc.drawCircle(centerX, centerY, radius);
    }

    // -------------------------------------------------------------------------
    // Pure, Unit-Testable Formatting Helpers
    // -------------------------------------------------------------------------

    public static function formatDistanceNumber(meters as Number, includeComma as Boolean) as String {
        if (meters < 0) {
            meters = 0;
        }
        if (!includeComma || meters < 1000) {
            return meters.format("%d");
        }
        var thousands = meters / 1000;
        var remainder = meters % 1000;
        return thousands.format("%d") + "," + remainder.format("%03d");
    }

    public static function formatElapsedTime(totalSeconds as Float) as String {
        var wholeSec = Math.floor(totalSeconds).toNumber();
        if (wholeSec < 0) {
            wholeSec = 0;
        }
        var hours = wholeSec / 3600;
        var minutes = (wholeSec % 3600) / 60;
        var seconds = wholeSec % 60;
        if (hours > 0) {
            return hours.format("%02d") + ":" + minutes.format("%02d") + ":" + seconds.format("%02d");
        }
        return minutes.format("%02d") + ":" + seconds.format("%02d");
    }

    //! Formats countdown seconds as "MM:SS" (>= 0.0) or "+MM:SS" when overtime (< 0.0).
    public static function formatCountdown(remainingSeconds as Float) as String {
        if (remainingSeconds < 0.0) {
            var overSec = Math.floor(-remainingSeconds).toNumber();
            var overMin = overSec / 60;
            var overRem = overSec % 60;
            return "+" + overMin.format("%02d") + ":" + overRem.format("%02d");
        }
        var ceilSec = Math.ceil(remainingSeconds).toNumber();
        if (ceilSec < 0) {
            ceilSec = 0;
        }
        var minutes = ceilSec / 60;
        var seconds = ceilSec % 60;
        return minutes.format("%02d") + ":" + seconds.format("%02d");
    }
}
