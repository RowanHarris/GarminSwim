import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.WatchUi;

//! Ultra-clean, high-contrast Venu 3 (454x454 AMOLED) swim display.
//!
//! Maximizes legibility through swim goggles by removing horizontal dividers,
//! tightening vertical padding, and auto-fitting Venu 3 scalable vector fonts
//! to the exact circular chord width of the 454x454 display inside onLayout():
//!   1. Total Distance (top, large font, e.g. "1,000m")
//!   2. Total Elapsed Time (middle equator, edge-to-edge hero font, "MM:SS" or "HH:MM:SS")
//!   3. Average Pace (bottom, clean secondary font, "MM:SS/100m")
//!
//! An outer amber bezel ring appears whenever recording is not running
//! (initial Ready state and Paused state) and disappears while actively swimming.
class SwimView extends WatchUi.View {

    // High-contrast monochrome AMOLED palette (amber ring used strictly for PAUSED cue)
    private static const COLOR_PAUSED_RING as Number = 0xFFAA00;
    private static const COLOR_PROVISIONAL_DIST as Number = 0xB0C4DE;
    private static const COLOR_UNIT as Number = 0xB8B8B8;

    // Fallback default vector font sizes (auto-fitted to exact device metrics in onLayout)
    private static const DEFAULT_DIST_SHORT_PX as Number = 160;
    private static const DEFAULT_DIST_PX as Number = 146;
    private static const DEFAULT_DIST_LONG_PX as Number = 124;
    private static const DEFAULT_DIST_UNIT_PX as Number = 42;
    private static const DEFAULT_TIME_SHORT_PX as Number = 224;
    private static const DEFAULT_TIME_LONG_PX as Number = 148;
    private static const DEFAULT_PACE_PX as Number = 108;
    private static const DEFAULT_PACE_UNIT_PX as Number = 34;

    // Yantramanav-Regular exact capHeight / ascender ratio (650 / 939)
    private static const CAP_TO_ASCENT_RATIO as Float = 0.692;

    private var _app as SwimApp;

    private var _fontDistanceShort as Graphics.FontType;
    private var _fontDistance as Graphics.FontType;
    private var _fontDistanceLong as Graphics.FontType;
    private var _fontDistanceUnit as Graphics.FontType;
    private var _fontTimeShort as Graphics.FontType;
    private var _fontTimeLong as Graphics.FontType;
    private var _fontPace as Graphics.FontType;
    private var _fontPaceUnit as Graphics.FontType;
    private var _usingVectorFonts as Boolean;
    private var _layoutFitted as Boolean;

    // Dynamically computed tight vertical band centers (pixels)
    private var _distY as Number;
    private var _timeY as Number;
    private var _paceY as Number;

    public function initialize(app as SwimApp) {
        View.initialize();
        _app = app;

        _fontDistanceShort = Graphics.FONT_NUMBER_THAI_HOT;
        _fontDistance = Graphics.FONT_NUMBER_THAI_HOT;
        _fontDistanceLong = Graphics.FONT_NUMBER_HOT;
        _fontDistanceUnit = Graphics.FONT_MEDIUM;
        _fontTimeShort = Graphics.FONT_NUMBER_THAI_HOT;
        _fontTimeLong = Graphics.FONT_NUMBER_HOT;
        _fontPace = Graphics.FONT_NUMBER_HOT;
        _fontPaceUnit = Graphics.FONT_SMALL;
        _usingVectorFonts = false;
        _layoutFitted = false;

        _distY = 117;
        _timeY = 239;
        _paceY = 347;

        loadDefaultVectorFonts();
    }

    //! Auto-fits every vector font against real Venu 3 device metrics so Distance and
    //! Total Time fill the maximum safe chord of the round display with tight vertical
    //! spacing and zero bezel clipping.
    public function onLayout(dc as Graphics.Dc) as Void {
        if (_layoutFitted) {
            return;
        }
        _layoutFitted = true;

        var width = dc.getWidth();
        var height = dc.getHeight();
        var centerY = height / 2;

        var numFaces = ["YantramanavRegular", "RobotoRegular"] as Array<String>;
        var unitFaces = ["RobotoRegular"] as Array<String>;

        // 1. Hero Total Time across the widest equator of the round watch (~87% of diameter)
        var maxTimeW = (width * 87) / 100;
        var maxTimeInkH = (height * 27) / 100;
        var vTimeShort = fitVectorFont(dc, numFaces, "88:88", maxTimeW, maxTimeInkH, 260, 100);
        var vTimeLong = fitVectorFont(dc, numFaces, "88:88:88", maxTimeW, maxTimeInkH, 180, 76);

        // 2. Compact unit fonts sized cleanly relative to screen height
        var vDistUnit = loadVectorFont(unitFaces, (height * 95) / 1000);
        var vPaceUnit = loadVectorFont(unitFaces, (height * 75) / 1000);

        // 3. Top Distance band (~63% chord width inside the upper arc, tight above Time)
        var distBandW = (width * 63) / 100;
        var distUnitW = (vDistUnit != null) ? (dc.getTextDimensions("m", vDistUnit)[0] + 4) : 34;
        var maxDistDigitsW = distBandW - distUnitW;
        var vDistShort = fitVectorFont(dc, numFaces, "850", maxDistDigitsW, (height * 21) / 100, 210, 88);
        var vDist = fitVectorFont(dc, numFaces, "8,850", maxDistDigitsW, (height * 20) / 100, 196, 80);
        var vDistLong = fitVectorFont(dc, numFaces, "88,850", maxDistDigitsW, (height * 18) / 100, 168, 70);

        // 4. Bottom Pace band (~63% chord width inside the lower arc, tight below Time)
        var paceBandW = (width * 63) / 100;
        var paceUnitW = (vPaceUnit != null) ? (dc.getTextDimensions("/100m", vPaceUnit)[0] + 4) : 84;
        var maxPaceDigitsW = paceBandW - paceUnitW;
        var vPace = fitVectorFont(dc, numFaces, "08:88", maxPaceDigitsW, (height * 13) / 100, 144, 60);

        if (vTimeShort != null && vTimeLong != null &&
            vDistShort != null && vDist != null && vDistLong != null && vDistUnit != null &&
            vPace != null && vPaceUnit != null) {
            _fontTimeShort = vTimeShort;
            _fontTimeLong = vTimeLong;
            _fontDistanceShort = vDistShort;
            _fontDistance = vDist;
            _fontDistanceLong = vDistLong;
            _fontDistanceUnit = vDistUnit;
            _fontPace = vPace;
            _fontPaceUnit = vPaceUnit;
            _usingVectorFonts = true;

            // Tight vertical packing computed directly from real inked digit cap-heights
            var timeInkH = estimateInkHeight(_fontTimeShort);
            var distInkH = estimateInkHeight(_fontDistance);
            var paceInkH = estimateInkHeight(_fontPace);

            // Sit giant Time slightly below true center to give Distance extra top-arc room
            _timeY = centerY + ((height * 26) / 1000);

            var rawDistY = _timeY - (timeInkH / 2) - 26 - (distInkH / 2);
            var minDistY = (height * 24) / 100;
            _distY = (rawDistY < minDistY) ? minDistY : rawDistY;

            var rawPaceY = _timeY + (timeInkH / 2) + 22 + (paceInkH / 2);
            var maxPaceY = (height * 79) / 100;
            _paceY = (rawPaceY > maxPaceY) ? maxPaceY : rawPaceY;
        }
    }

    private function loadDefaultVectorFonts() as Void {
        var numFaces = ["YantramanavRegular", "RobotoRegular"] as Array<String>;
        var unitFaces = ["RobotoRegular"] as Array<String>;

        var vDistShort = loadVectorFont(numFaces, DEFAULT_DIST_SHORT_PX);
        var vDist = loadVectorFont(numFaces, DEFAULT_DIST_PX);
        var vDistLong = loadVectorFont(numFaces, DEFAULT_DIST_LONG_PX);
        var vDistUnit = loadVectorFont(unitFaces, DEFAULT_DIST_UNIT_PX);
        var vTimeShort = loadVectorFont(numFaces, DEFAULT_TIME_SHORT_PX);
        var vTimeLong = loadVectorFont(numFaces, DEFAULT_TIME_LONG_PX);
        var vPace = loadVectorFont(numFaces, DEFAULT_PACE_PX);
        var vPaceUnit = loadVectorFont(unitFaces, DEFAULT_PACE_UNIT_PX);

        if (vDistShort != null && vDist != null && vDistLong != null && vDistUnit != null &&
            vTimeShort != null && vTimeLong != null &&
            vPace != null && vPaceUnit != null) {
            _fontDistanceShort = vDistShort;
            _fontDistance = vDist;
            _fontDistanceLong = vDistLong;
            _fontDistanceUnit = vDistUnit;
            _fontTimeShort = vTimeShort;
            _fontTimeLong = vTimeLong;
            _fontPace = vPace;
            _fontPaceUnit = vPaceUnit;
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

        // 1. Pure black AMOLED background
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setAntiAlias(true);

        // Outer amber ring whenever recording is stopped (Ready on launch or Paused);
        // disappears completely while actively swimming.
        if (_app.getSessionState() != SwimApp.SESSION_ACTIVE) {
            drawStatusRing(dc, centerX, height / 2, COLOR_PAUSED_RING, 8);
        }

        // ---------------------------------------------------------------------
        // Metric 1 (Top): Total Distance (provisional +1 lap shown in cool silver
        // right at the wall turn, locking to pure white once Garmin confirms)
        // ---------------------------------------------------------------------
        var distMeters = _app.getDisplayDistanceMeters();
        var distColor = _app.isDistanceProvisional() ? COLOR_PROVISIONAL_DIST : Graphics.COLOR_WHITE;
        var distDigits = SwimView.formatDistanceNumber(distMeters, _usingVectorFonts);
        var distFont = _fontDistance;
        if (distMeters >= 10000) {
            distFont = _fontDistanceLong;
        } else if (distMeters < 1000) {
            distFont = _fontDistanceShort;
        }
        drawValueWithUnit(
            dc,
            centerX,
            _distY,
            distDigits,
            distFont,
            "m",
            _fontDistanceUnit,
            distColor,
            COLOR_UNIT,
            4
        );

        // ---------------------------------------------------------------------
        // Metric 2 (Middle Equator — Hero): Total Elapsed Time (MM:SS or HH:MM:SS)
        // ---------------------------------------------------------------------
        var elapsedSec = _app.getActiveElapsedSeconds();
        var timeStr = SwimView.formatElapsedTime(elapsedSec);
        var timeFont = (elapsedSec >= 3600.0) ? _fontTimeLong : _fontTimeShort;

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            centerX,
            _timeY,
            timeFont,
            timeStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        // ---------------------------------------------------------------------
        // Metric 3 (Bottom): Average Pace (MM:SS/100m)
        // ---------------------------------------------------------------------
        var paceSecPer100m = _app.getAveragePaceSecPer100m();
        var paceDigits = SwimView.formatPaceTime(paceSecPer100m);
        drawValueWithUnit(
            dc,
            centerX,
            _paceY,
            paceDigits,
            _fontPace,
            "/100m",
            _fontPaceUnit,
            Graphics.COLOR_WHITE,
            COLOR_UNIT,
            4
        );
    }

    //! Draws a large primary numeric value paired with a tight right-hand unit suffix,
    //! horizontally centered as a single visual block.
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

    //! Formats integer meters with optional thousands separator (e.g. "1,500" or "1500").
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

    //! Formats active swim time as "MM:SS" (< 1 hour) or "HH:MM:SS" (>= 1 hour).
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

    //! Formats average pace (seconds per 100m) as "MM:SS", or "--:--" when distance is 0.
    public static function formatPaceTime(paceSecPer100m as Float) as String {
        if (paceSecPer100m <= 0.0) {
            return "--:--";
        }
        var roundedSec = Math.round(paceSecPer100m).toNumber();
        if (roundedSec <= 0) {
            return "--:--";
        }
        // Cap displayable pace at 99:59 to keep layout tidy if paused/drifting excessively
        if (roundedSec > 5999) {
            roundedSec = 5999;
        }
        var minutes = roundedSec / 60;
        var seconds = roundedSec % 60;
        return minutes.format("%02d") + ":" + seconds.format("%02d");
    }
}
