import Foundation
import CoreImage
import CoreGraphics
import Metal

internal struct ColorLUT {
    let dimension: Int
    let data: Data
    let texture: MTLTexture?
    
    init(dimension: Int, data: Data, texture: MTLTexture? = nil) {
        self.dimension = dimension
        self.data = data
        self.texture = texture
    }
}

internal struct ComputeLUTParams {
    struct ColorBalanceValue {
        var hue: Float
        var saturation: Float
        var brightness: Float
        
        init(_ val: ImageCore.ColorBalanceValue) {
            self.hue = Float(val.hue)
            self.saturation = Float(val.saturation)
            self.brightness = Float(val.brightness)
        }
    }
    
    var exposure: Float
    var contrast: Float
    var brightness: Float
    var saturation: Float
    
    var shadow: ColorBalanceValue
    var midtone: ColorBalanceValue
    var highlight: ColorBalanceValue
    var master: ColorBalanceValue
    
    struct ColorCorrection {
        var hueRotation: Float
        var saturationChange: Float
        var lightnessChange: Float
        var lowHue: Float
        var highHue: Float
        var lowSaturation: Float
        var highSaturation: Float
        var homogeneityHue: Float
        var homogeneitySaturation: Float
        var homogeneityLightness: Float
    }
    
    var correctionCount: Int32
    var corrections: (
        ColorCorrection, ColorCorrection, ColorCorrection, ColorCorrection,
        ColorCorrection, ColorCorrection, ColorCorrection, ColorCorrection,
        ColorCorrection, ColorCorrection, ColorCorrection, ColorCorrection,
        ColorCorrection, ColorCorrection, ColorCorrection, ColorCorrection
    )
    
    init(settings: IC_ProcessSettings) {
        self.exposure = settings.exposure
        self.contrast = settings.contrast
        self.brightness = settings.brightness
        self.saturation = settings.saturation
        self.shadow = ColorBalanceValue(settings.colorBalance.shadow)
        self.midtone = ColorBalanceValue(settings.colorBalance.midtone)
        self.highlight = ColorBalanceValue(settings.colorBalance.highlight)
        self.master = ColorBalanceValue(settings.colorBalance.master)
        
        let list = settings.colorCorrectionList
        self.correctionCount = Int32(min(list.count, 16))
        
        let emptyCorr = ColorCorrection(hueRotation: 0, saturationChange: 0, lightnessChange: 0, lowHue: 0, highHue: 0, lowSaturation: 0, highSaturation: 0, homogeneityHue: 0, homogeneitySaturation: 0, homogeneityLightness: 0)
        var corrs = [emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr, emptyCorr]
        
        for i in 0..<Int(self.correctionCount) {
            let c = list.corrections[i]
            corrs[i] = ColorCorrection(
                hueRotation: Float(c.hueRotation),
                saturationChange: Float(c.saturationChange),
                lightnessChange: Float(c.lightnessChange),
                lowHue: Float(c.lowHue),
                highHue: Float(c.highHue),
                lowSaturation: Float(c.lowSaturation),
                highSaturation: Float(c.highSaturation),
                homogeneityHue: Float(c.homogeneityHue),
                homogeneitySaturation: Float(c.homogeneitySaturation),
                homogeneityLightness: Float(c.homogeneityLightness)
            )
        }
        
        self.corrections = (
            corrs[0], corrs[1], corrs[2], corrs[3],
            corrs[4], corrs[5], corrs[6], corrs[7],
            corrs[8], corrs[9], corrs[10], corrs[11],
            corrs[12], corrs[13], corrs[14], corrs[15]
        )
    }
}

internal struct LUTKey: Hashable {
    let exposure: Float
    let contrast: Float
    let brightness: Float
    let saturation: Float
    let colorBalance: ColorBalanceSettings
    let curveX: ICCurve
    let curveR: ICCurve
    let curveG: ICCurve
    let curveB: ICCurve
    let curveL: ICCurve
    let levels: IC_LevelsSettings
    let colorCorrectionList: IC_ColorCorrectionList
    
    init(settings: IC_ProcessSettings) {
        self.exposure = settings.exposure
        self.contrast = settings.contrast
        self.brightness = settings.brightness
        self.saturation = settings.saturation
        self.colorBalance = settings.colorBalance
        self.curveX = settings.gradationCurves.curveX
        self.curveR = settings.gradationCurves.curveR
        self.curveG = settings.gradationCurves.curveG
        self.curveB = settings.gradationCurves.curveB
        self.curveL = settings.gradationCurves.curveL
        self.levels = settings.levels
        self.colorCorrectionList = settings.colorCorrectionList
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(exposure)
        hasher.combine(contrast)
        hasher.combine(brightness)
        hasher.combine(saturation)
        hashColorBalance(colorBalance, into: &hasher)
        hashCurve(curveX, into: &hasher)
        hashCurve(curveR, into: &hasher)
        hashCurve(curveG, into: &hasher)
        hashCurve(curveB, into: &hasher)
        hashCurve(curveL, into: &hasher)
        hashLevels(levels, into: &hasher)
        hashColorCorrectionList(colorCorrectionList, into: &hasher)
    }
    
    static func == (lhs: LUTKey, rhs: LUTKey) -> Bool {
        var lh = Hasher()
        lhs.hash(into: &lh)
        var rh = Hasher()
        rhs.hash(into: &rh)
        return lh.finalize() == rh.finalize()
    }
    
    private func hashColorBalance(_ balance: ColorBalanceSettings, into hasher: inout Hasher) {
        hashColorBalanceValue(balance.shadow, into: &hasher)
        hashColorBalanceValue(balance.midtone, into: &hasher)
        hashColorBalanceValue(balance.highlight, into: &hasher)
        hashColorBalanceValue(balance.master, into: &hasher)
    }
    
    private func hashColorBalanceValue(_ value: ColorBalanceValue, into hasher: inout Hasher) {
        hasher.combine(value.hue)
        hasher.combine(value.saturation)
        hasher.combine(value.brightness)
    }
    
    private func hashCurve(_ curve: ICCurve, into hasher: inout Hasher) {
        hasher.combine(curve.count)
        for index in 0..<Int(curve.count) {
            let point = curve.points[index]
            hasher.combine(point.x.bitPattern)
            hasher.combine(point.y.bitPattern)
        }
    }
    
    private func hashColorCorrectionList(_ list: IC_ColorCorrectionList, into hasher: inout Hasher) {
        hasher.combine(list.count)
        let count = Int(list.count)
        guard count > 0 else { return }
        for index in 0..<count {
            let corr = list.corrections[index]
            hasher.combine(corr.hueRotation.bitPattern)
            hasher.combine(corr.saturationChange.bitPattern)
            hasher.combine(corr.lightnessChange.bitPattern)
            hasher.combine(corr.red.bitPattern)
            hasher.combine(corr.green.bitPattern)
            hasher.combine(corr.blue.bitPattern)
            hasher.combine(corr.lowHue.bitPattern)
            hasher.combine(corr.highHue.bitPattern)
            hasher.combine(corr.lowSaturation.bitPattern)
            hasher.combine(corr.highSaturation.bitPattern)
            hasher.combine(corr.smoothness.bitPattern)
            hasher.combine(corr.homogeneityHue.bitPattern)
            hasher.combine(corr.homogeneitySaturation.bitPattern)
            hasher.combine(corr.homogeneityLightness.bitPattern)
            hasher.combine(corr.pieType)
            hasher.combine(corr.isLocal)
            hasher.combine(corr.isInverted)
        }
    }

    private func hashLevels(_ settings: IC_LevelsSettings, into hasher: inout Hasher) {
        for levels in [settings.levelsRGB, settings.levelsR, settings.levelsG, settings.levelsB] {
            hasher.combine(levels.shadow.bitPattern)
            hasher.combine(levels.highlight.bitPattern)
            hasher.combine(levels.midtone.bitPattern)
            hasher.combine(levels.targetShadow.bitPattern)
            hasher.combine(levels.targetHighlight.bitPattern)
        }
    }
}

internal func levelsAreNeutral(_ settings: IC_LevelsSettings) -> Bool {
    func isNeutral(_ levels: IC_Levels) -> Bool {
        guard levels.shadow == 0, levels.highlight == 1, levels.midtone == 1 else {
            return false
        }
        return levels.targetShadow == 0 && levels.targetHighlight == 1
    }
    return isNeutral(settings.levelsRGB)
        && isNeutral(settings.levelsR)
        && isNeutral(settings.levelsG)
        && isNeutral(settings.levelsB)
}

internal final class ColorLUTOperation: ImageOperation {
    private let filter = CIFilter(name: "CIColorCube")!
    
    func execute(input: CIImage, settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> CIImage {
        guard let lut = ComputeLUTCache.shared.lut(for: settings, parameters: parameters) else {
            return input
        }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(lut.dimension, forKey: "inputCubeDimension")
        filter.setValue(lut.data, forKey: "inputCubeData")
        return filter.outputImage ?? input
    }
}

/// Cache for ComputeLUT results keyed by settings + quality + viewport.
internal final class ComputeLUTCache: MemoryEvictable {
    struct Key: Hashable {
        let lutKey: LUTKey
        let quality: IC_ProcessQuality
        let viewportBucket: Int
    }
    
    private struct Entry {
        let lut: ColorLUT
        let timestamp: Date
        var lastAccess: Date
        var accessCount: Int
    }

    static let shared = ComputeLUTCache()
    
    private let builder = ColorLUTBuilder()
    private let metalBuilder = MetalColorLUTBuilder()
    private let queue = DispatchQueue(label: "ImageCore.ComputeLUTCache")
    private var entries: [Key: Entry] = [:]
    private var lru: [Key] = []
    private let maxItems: Int
    private let ttl: TimeInterval = 600 // 10 minutes
    
    init(maxItems: Int = 32) {
        self.maxItems = maxItems
        
        VRAMMonitor.shared.register(cache: self, priority: 50)
    }
    
    func lut(for settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> ColorLUT? {
        let key = Key(lutKey: LUTKey(settings: settings),
                      quality: parameters.quality,
                      viewportBucket: viewportBucket(for: parameters.viewport, settings: settings))
        if let cached = queue.sync(execute: { () -> ColorLUT? in
            if let entry = entries[key] {
                if Date().timeIntervalSince(entry.timestamp) > ttl {
                    entries.removeValue(forKey: key)
                    if let index = lru.firstIndex(of: key) {
                        lru.remove(at: index)
                    }
                    return nil
                }
                touch(key)
                return entry.lut
            }
            return nil
        }) {
            return cached
        }
        
        let lut: ColorLUT
        if let metalBuilder = metalBuilder, levelsAreNeutral(settings.levels) {
            // Async GPU generation
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                metalBuilder.buildAsync(settings: settings) { metalLUT in
                    guard let self = self, let finalLUT = metalLUT else { return }
                    self.queue.sync {
                        let now = Date()
                        self.entries[key] = Entry(lut: finalLUT, timestamp: now, lastAccess: now, accessCount: 1)
                        self.touch(key)
                        self.enforceLimits()
                        // In a real app, we would post a Notification here to trigger a UI refresh
                    }
                }
            }
            return nil // Return nil immediately so the render pipeline doesn't block
        } else {
            lut = builder.build(settings: settings)
            queue.sync {
                let now = Date()
                entries[key] = Entry(lut: lut, timestamp: now, lastAccess: now, accessCount: 1)
                touch(key)
                enforceLimits()
            }
            return lut
        }
    }
    
    private func viewportBucket(for rect: CGRect?, settings: IC_ProcessSettings) -> Int {
        guard let rect = rect, !isGlobalOnly(settings: settings) else { return 0 }
        
        // Round to 5% increments
        let rx = Int((rect.origin.x * 20).rounded())
        let ry = Int((rect.origin.y * 20).rounded())
        let rw = Int((rect.size.width * 20).rounded())
        let rh = Int((rect.size.height * 20).rounded())
        
        var hasher = Hasher()
        hasher.combine(rx)
        hasher.combine(ry)
        hasher.combine(rw)
        hasher.combine(rh)
        return hasher.finalize()
    }

    private func isGlobalOnly(settings: IC_ProcessSettings) -> Bool {
        // A LUT is viewport-dependent if it contains local color corrections
        // or if there are visible local adjustment layers
        let hasLocalCorrections = settings.colorCorrectionList.corrections.prefix(Int(settings.colorCorrectionList.count)).contains { $0.isLocal }
        let hasVisibleLayers = settings.localAdjustments.contains { $0.isVisible && $0.opacity > 0 }
        return !hasLocalCorrections && !hasVisibleLayers
    }
    
    private func touch(_ key: Key) {
        if let index = lru.firstIndex(of: key) {
            lru.remove(at: index)
        }
        lru.append(key)
        entries[key]?.lastAccess = Date()
        entries[key]?.accessCount += 1
    }
    
    private func enforceLimits() {
        let now = Date()
        // TTL Check
        let expiredKeys = entries.filter { now.timeIntervalSince($0.value.timestamp) > ttl }.map { $0.key }
        for key in expiredKeys {
            entries.removeValue(forKey: key)
            if let index = lru.firstIndex(of: key) {
                lru.remove(at: index)
            }
        }

        // LRU check
        while entries.count > maxItems, let oldest = lru.first {
            lru.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }
    
    func evict(amount: Int) -> Int {
        return queue.sync {
            var freed = 0
            while freed < amount, let oldest = lru.first {
                lru.removeFirst()
                if let removed = entries.removeValue(forKey: oldest) {
                    let cost = removed.lut.data.count
                    freed += cost
                }
            }
            return freed
        }
    }
    
    func clearAll() {
        queue.sync {
            entries.removeAll()
            lru.removeAll()
        }
    }
}

internal final class ColorLUTBuilder {
    private let dimension = 33
    
    func build(settings: IC_ProcessSettings) -> ColorLUT {
        let size = dimension * dimension * dimension * 4
        var cubeData = [Float](repeating: 0, count: size)
        
        let curveX = CurvesKernels.generateLUT(from: settings.gradationCurves.curveX.points,
                                               count: Int(settings.gradationCurves.curveX.count))
        let curveL = CurvesKernels.generateLUT(from: settings.gradationCurves.curveL.points,
                                               count: Int(settings.gradationCurves.curveL.count))
        let curveR = CurvesKernels.generateLUT(from: settings.gradationCurves.curveR.points,
                                               count: Int(settings.gradationCurves.curveR.count))
        let curveG = CurvesKernels.generateLUT(from: settings.gradationCurves.curveG.points,
                                               count: Int(settings.gradationCurves.curveG.count))
        let curveB = CurvesKernels.generateLUT(from: settings.gradationCurves.curveB.points,
                                               count: Int(settings.gradationCurves.curveB.count))
        
        var index = 0
        for b in 0..<dimension {
            for g in 0..<dimension {
                for r in 0..<dimension {
                    var rf = Float(r) / Float(dimension - 1)
                    var gf = Float(g) / Float(dimension - 1)
                    var bf = Float(b) / Float(dimension - 1)
                    
                    applyLevels(settings.levels, r: &rf, g: &gf, b: &bf)
                    applyColorBalance(settings.colorBalance, r: &rf, g: &gf, b: &bf)
                    applyCurves(curveX: curveX, curveL: curveL, curveR: curveR, curveG: curveG, curveB: curveB, r: &rf, g: &gf, b: &bf)
                    applyColorCorrections(settings.colorCorrectionList, r: &rf, g: &gf, b: &bf)
                    
                    cubeData[index] = clamp(rf)
                    cubeData[index + 1] = clamp(gf)
                    cubeData[index + 2] = clamp(bf)
                    cubeData[index + 3] = 1.0
                    index += 4
                }
            }
        }
        
        let data = cubeData.withUnsafeBufferPointer { buffer in
            Data(buffer: buffer)
        }
        
        return ColorLUT(dimension: dimension, data: data)
    }
    
    private func applyColorBalance(_ settings: ColorBalanceSettings, r: inout Float, g: inout Float, b: inout Float) {
        var rr = r
        var gg = g
        var bb = b
        AdjustmentKernels.applyColorBalance(r: &rr, g: &gg, b: &bb, count: 1, settings: settings)
        r = rr; g = gg; b = bb
    }

    private func applyLevels(_ settings: IC_LevelsSettings, r: inout Float, g: inout Float, b: inout Float) {
        r = applyLevel(settings.levelsRGB, to: r)
        g = applyLevel(settings.levelsRGB, to: g)
        b = applyLevel(settings.levelsRGB, to: b)
        r = applyLevel(settings.levelsR, to: r)
        g = applyLevel(settings.levelsG, to: g)
        b = applyLevel(settings.levelsB, to: b)
    }

    private func applyLevel(_ levels: IC_Levels, to value: Float) -> Float {
        let inputRange = max(0.0001, levels.highlight - levels.shadow)
        let normalized = clamp((value - levels.shadow) / inputRange)
        let gamma = max(0.01, levels.midtone)
        let corrected = pow(normalized, 1 / gamma)
        return levels.targetShadow
            + corrected * (levels.targetHighlight - levels.targetShadow)
    }
    
    private func applyCurves(curveX: [Float], curveL: [Float], curveR: [Float], curveG: [Float], curveB: [Float], r: inout Float, g: inout Float, b: inout Float) {
        r = sampleCurve(curveX, value: r)
        g = sampleCurve(curveX, value: g)
        b = sampleCurve(curveX, value: b)

        let luma = 0.299 * r + 0.587 * g + 0.114 * b
        let mappedLuma = sampleCurve(curveL, value: luma)
        if luma > 0.0001 {
            let scale = mappedLuma / luma
            r *= scale; g *= scale; b *= scale
        } else {
            r = mappedLuma; g = mappedLuma; b = mappedLuma
        }
        
        r = sampleCurve(curveR, value: r)
        g = sampleCurve(curveG, value: g)
        b = sampleCurve(curveB, value: b)
    }
    
    private func applyColorCorrections(_ list: IC_ColorCorrectionList, r: inout Float, g: inout Float, b: inout Float) {
        guard list.count > 0 else { return }
        var rr = [r]
        var gg = [g]
        var bb = [b]
        rr.withUnsafeMutableBufferPointer { rPtr in
            gg.withUnsafeMutableBufferPointer { gPtr in
                bb.withUnsafeMutableBufferPointer { bPtr in
                    guard let rBase = rPtr.baseAddress,
                          let gBase = gPtr.baseAddress,
                          let bBase = bPtr.baseAddress else { return }
                    ColorCorrectionKernels.applyCorrections(list, toR: rBase, toG: gBase, toB: bBase, count: 1)
                }
            }
        }
        r = rr[0]; g = gg[0]; b = bb[0]
    }
    
    private func sampleCurve(_ lut: [Float], value: Float) -> Float {
        guard !lut.isEmpty else { return clamp(value) }
        let clamped = clamp(value)
        let maxIndex = Float(lut.count - 1)
        let pos = clamped * maxIndex
        let lower = Int(floor(pos))
        let upper = min(lower + 1, lut.count - 1)
        let t = pos - Float(lower)
        return lut[lower] + (lut[upper] - lut[lower]) * t
    }
    
    private func clamp(_ value: Float) -> Float {
        max(0.0, min(1.0, value))
    }
}

internal final class LocalColorLUTCache {
    static let shared = LocalColorLUTCache()

    private let builder = ColorLUTBuilder()
    private let lock = NSLock()
    private var entries: [LUTKey: ColorLUT] = [:]
    private var order: [LUTKey] = []
    private let capacity = 32

    func lut(for settings: IC_ProcessSettings) -> ColorLUT {
        let key = LUTKey(settings: settings)
        lock.lock()
        if let cached = entries[key] {
            touch(key)
            lock.unlock()
            return cached
        }
        lock.unlock()

        let lut = builder.build(settings: settings)
        lock.lock()
        entries[key] = lut
        touch(key)
        while order.count > capacity, let oldest = order.first {
            order.removeFirst()
            entries.removeValue(forKey: oldest)
        }
        lock.unlock()
        return lut
    }

    private func touch(_ key: LUTKey) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}

internal final class MetalColorLUTBuilder {
    private static let embeddedKernelSource = #"""
#include <metal_stdlib>
using namespace metal;

struct ComputeLUTParams {
    float exposure;
    float contrast;
    float brightness;
    float saturation;

    struct ColorBalanceValue {
        float hue;
        float saturation;
        float brightness;
    };

    ColorBalanceValue shadow;
    ColorBalanceValue midtone;
    ColorBalanceValue highlight;
    ColorBalanceValue master;

    struct ColorCorrection {
        float hueRotation;
        float saturationChange;
        float lightnessChange;
        float lowHue;
        float highHue;
        float lowSaturation;
        float highSaturation;
        float homogeneityHue;
        float homogeneitySaturation;
        float homogeneityLightness;
    };

    int correctionCount;
    ColorCorrection corrections[16];
};

static float3 rgbToHsl(float3 rgb) {
    float maxV = max(rgb.r, max(rgb.g, rgb.b));
    float minV = min(rgb.r, min(rgb.g, rgb.b));
    float delta = maxV - minV;

    float h = 0.0;
    float s = 0.0;
    float l = (maxV + minV) / 2.0;

    if (delta > 0.0001) {
        s = l > 0.5 ? delta / (2.0 - maxV - minV) : delta / (maxV + minV);

        if (maxV == rgb.r) {
            h = (rgb.g - rgb.b) / delta + (rgb.g < rgb.b ? 6.0 : 0.0);
        } else if (maxV == rgb.g) {
            h = (rgb.b - rgb.r) / delta + 2.0;
        } else {
            h = (rgb.r - rgb.g) / delta + 4.0;
        }
        h /= 6.0;
    }

    return float3(h, s, l);
}

static float hueToRgb(float t1, float t2, float t3) {
    float t = t3;
    if (t < 0.0) t += 1.0;
    if (t > 1.0) t -= 1.0;
    if (t < 1.0/6.0) return t1 + (t2 - t1) * 6.0 * t;
    if (t < 1.0/2.0) return t2;
    if (t < 2.0/3.0) return t1 + (t2 - t1) * (2.0/3.0 - t) * 6.0;
    return t1;
}

static float3 hslToRgb(float3 hsl) {
    float h = hsl.x;
    float s = hsl.y;
    float l = hsl.z;

    if (s == 0.0) {
        return float3(l, l, l);
    }

    float q = l < 0.5 ? l * (1.0 + s) : l + s - l * s;
    float p = 2.0 * l - q;

    float r = hueToRgb(p, q, h + 1.0/3.0);
    float g = hueToRgb(p, q, h);
    float b = hueToRgb(p, q, h - 1.0/3.0);

    return float3(r, g, b);
}

static float3 applyColorCorrections(float3 rgb, ComputeLUTParams params) {
    if (params.correctionCount <= 0) return rgb;

    for (int i = 0; i < params.correctionCount; ++i) {
        ComputeLUTParams::ColorCorrection corr = params.corrections[i];

        float3 hsl = rgbToHsl(rgb);
        float h = hsl.x;
        float s = hsl.y;
        float l = hsl.z;

        bool inRange = false;
        if (corr.lowHue < corr.highHue) {
            inRange = (h >= corr.lowHue && h <= corr.highHue);
        } else {
            inRange = (h >= corr.lowHue || h <= corr.highHue);
        }

        if (inRange && s >= corr.lowSaturation && s <= corr.highSaturation) {
            float weight = 1.0;

            h += (corr.hueRotation / 360.0) * weight;
            if (h > 1.0) h -= 1.0;
            if (h < 0.0) h += 1.0;

            s += (corr.saturationChange / 100.0) * weight;
            s = clamp(s, 0.0, 1.0);

            l += (corr.lightnessChange / 100.0) * weight;
            l = clamp(l, 0.0, 1.0);

            float targetHue = (corr.lowHue + corr.highHue) / 2.0;
            float hueDiff = h - targetHue;
            h -= hueDiff * (corr.homogeneityHue / 100.0) * weight;

            float targetSat = (corr.lowSaturation + corr.highSaturation) / 2.0;
            float satDiff = s - targetSat;
            s -= satDiff * (corr.homogeneitySaturation / 100.0) * weight;

            float targetLuma = 0.5;
            float lumaDiff = l - targetLuma;
            l -= lumaDiff * (corr.homogeneityLightness / 100.0) * weight;
        }

        rgb = hslToRgb(float3(h, s, l));
    }
    return rgb;
}

static float3 applyRegionAdjustment(float3 rgb, float weight, ComputeLUTParams::ColorBalanceValue val) {
    if (weight <= 0.0) return rgb;

    // Convert polar (Hue/Sat) to RGB offset
    float radians = (val.hue - 90.0) * M_PI_F / 180.0;
    float strength = (val.saturation / 100.0) * weight;

    float dr = cos(radians) * strength;
    float dg = sin(radians) * strength;
    float db = -0.5 * strength; // Simplified luminance-preserving blue offset

    float3 offset = float3(dr, dg, db);
    rgb += offset;

    // Apply brightness/luminance
    float brightShift = (val.brightness / 100.0) * weight;
    rgb += float3(brightShift);

    return rgb;
}

static float3 applyColorBalance(float3 rgb, ComputeLUTParams params) {
    float luma = 0.299 * rgb.r + 0.587 * rgb.g + 0.114 * rgb.b;

    // 1. Calculate weights for each region
    float shadowWeight = pow(max(0.0, 1.0 - luma), 2.0);
    float highlightWeight = pow(max(0.0, luma), 2.0);
    float midtoneWeight = 1.0 - shadowWeight - highlightWeight;

    // 2. Apply adjustments per region
    rgb = applyRegionAdjustment(rgb, shadowWeight, params.shadow);
    rgb = applyRegionAdjustment(rgb, midtoneWeight, params.midtone);
    rgb = applyRegionAdjustment(rgb, highlightWeight, params.highlight);

    return rgb;
}

static float sampleCurve(texture1d<float, access::read> tex, float value) {
    float position = clamp(value, 0.0f, 1.0f) * float(tex.get_width() - 1);
    uint lower = uint(floor(position));
    uint upper = min(lower + 1, tex.get_width() - 1);
    return mix(tex.read(lower).r, tex.read(upper).r, position - float(lower));
}

kernel void compute_3d_lut(
    texture3d<float, access::write> outTexture [[texture(0)]],
    constant ComputeLUTParams &params [[buffer(0)]],
    texture1d<float, access::read> curveX [[texture(1)]],
    texture1d<float, access::read> curveL [[texture(2)]],
    texture1d<float, access::read> curveR [[texture(3)]],
    texture1d<float, access::read> curveG [[texture(4)]],
    texture1d<float, access::read> curveB [[texture(5)]],
    uint3 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outTexture.get_width() || gid.y >= outTexture.get_height() || gid.z >= outTexture.get_depth()) {
        return;
    }

    float3 rgb = float3(gid) / float3(outTexture.get_width() - 1, outTexture.get_height() - 1, outTexture.get_depth() - 1);

    // Exposure, contrast, brightness and saturation are separate pipeline
    // operations. This LUT mirrors ColorLUTBuilder and only folds the
    // color-balance, curve and advanced-color stages.
    rgb = applyColorBalance(rgb, params);

    // Curves
    rgb.r = sampleCurve(curveX, rgb.r);
    rgb.g = sampleCurve(curveX, rgb.g);
    rgb.b = sampleCurve(curveX, rgb.b);

    float luma = 0.299 * rgb.r + 0.587 * rgb.g + 0.114 * rgb.b;
    float mappedLuma = sampleCurve(curveL, luma);
    if (luma > 0.0001) {
        rgb *= (mappedLuma / luma);
    } else {
        rgb = float3(mappedLuma);
    }

    rgb.r = sampleCurve(curveR, rgb.r);
    rgb.g = sampleCurve(curveG, rgb.g);
    rgb.b = sampleCurve(curveB, rgb.b);

    // Color Corrections
    rgb = applyColorCorrections(rgb, params);

    outTexture.write(float4(clamp(rgb, 0.0, 1.0), 1.0), gid);
}
"""#

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLComputePipelineState
    private let dimension = 33
    
    init?() {
        guard let device = ImageCoreGPU.shared.device,
              let commandQueue = ImageCoreGPU.shared.commandQueue else { return nil }
        self.device = device
        self.commandQueue = commandQueue
        
        guard let function = Self.makeComputeFunction(device: device) else {
            return nil
        }
        do {
            self.pipelineState = try device.makeComputePipelineState(function: function)
        } catch {
            print("[MetalColorLUTBuilder] Pipeline setup failed: \(error)")
            return nil
        }
    }

    private static func makeComputeFunction(device: MTLDevice) -> MTLFunction? {
        var libraries: [MTLLibrary] = []

        if let packageLibrary = try? device.makeDefaultLibrary(bundle: .module) {
            libraries.append(packageLibrary)
        }
        if let processLibrary = device.makeDefaultLibrary() {
            libraries.append(processLibrary)
        }

        for library in libraries {
            if let function = library.makeFunction(name: "compute_3d_lut") {
                return function
            }
        }

        do {
            let library = try device.makeLibrary(source: embeddedKernelSource, options: nil)
            guard let function = library.makeFunction(name: "compute_3d_lut") else {
                print("[MetalColorLUTBuilder] Embedded library has no compute_3d_lut kernel")
                return nil
            }
            return function
        } catch {
            print("[MetalColorLUTBuilder] Embedded kernel compilation failed: \(error)")
            return nil
        }
    }
    
    func buildAsync(settings: IC_ProcessSettings, completion: @escaping (ColorLUT?) -> Void) {
        let params = ComputeLUTParams(settings: settings)
        
        guard let outTexture = create3DTexture(),
              let curveX = createCurveTexture(CurvesKernels.generateLUT(from: settings.gradationCurves.curveX.points, count: Int(settings.gradationCurves.curveX.count))),
              let curveL = createCurveTexture(CurvesKernels.generateLUT(from: settings.gradationCurves.curveL.points, count: Int(settings.gradationCurves.curveL.count))),
              let curveR = createCurveTexture(CurvesKernels.generateLUT(from: settings.gradationCurves.curveR.points, count: Int(settings.gradationCurves.curveR.count))),
              let curveG = createCurveTexture(CurvesKernels.generateLUT(from: settings.gradationCurves.curveG.points, count: Int(settings.gradationCurves.curveG.count))),
              let curveB = createCurveTexture(CurvesKernels.generateLUT(from: settings.gradationCurves.curveB.points, count: Int(settings.gradationCurves.curveB.count))),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            completion(nil)
            return
        }
        
        encoder.setComputePipelineState(pipelineState)
        encoder.setTexture(outTexture, index: 0)
        
        var paramsCopy = params
        encoder.setBytes(&paramsCopy, length: MemoryLayout<ComputeLUTParams>.size, index: 0)
        
        encoder.setTexture(curveX, index: 1)
        encoder.setTexture(curveL, index: 2)
        encoder.setTexture(curveR, index: 3)
        encoder.setTexture(curveG, index: 4)
        encoder.setTexture(curveB, index: 5)
        
        let threadgroupSize = MTLSize(width: 8, height: 8, depth: 8)
        let threadgroups = MTLSize(width: (dimension + threadgroupSize.width - 1) / threadgroupSize.width,
                                   height: (dimension + threadgroupSize.height - 1) / threadgroupSize.height,
                                   depth: (dimension + threadgroupSize.depth - 1) / threadgroupSize.depth)
        
        encoder.dispatchThreadgroups(threadgroups, threadsPerThreadgroup: threadgroupSize)
        encoder.endEncoding()
        
        commandBuffer.addCompletedHandler { [weak self] commandBuffer in
            guard let self = self else { return }
            guard commandBuffer.status == .completed else {
                if let error = commandBuffer.error {
                    print("[MetalColorLUTBuilder] GPU command failed: \(error)")
                }
                completion(nil)
                return
            }
            let lut = self.readBack(texture: outTexture)
            completion(lut)
        }
        
        commandBuffer.commit()
    }
    
    func build(settings: IC_ProcessSettings) -> ColorLUT? {
        let params = ComputeLUTParams(settings: settings)
        
        guard let outTexture = create3DTexture(),
              let curveX = createCurveTexture(CurvesKernels.generateLUT(from: settings.gradationCurves.curveX.points, count: Int(settings.gradationCurves.curveX.count))),
              let curveL = createCurveTexture(CurvesKernels.generateLUT(from: settings.gradationCurves.curveL.points, count: Int(settings.gradationCurves.curveL.count))),
              let curveR = createCurveTexture(CurvesKernels.generateLUT(from: settings.gradationCurves.curveR.points, count: Int(settings.gradationCurves.curveR.count))),
              let curveG = createCurveTexture(CurvesKernels.generateLUT(from: settings.gradationCurves.curveG.points, count: Int(settings.gradationCurves.curveG.count))),
              let curveB = createCurveTexture(CurvesKernels.generateLUT(from: settings.gradationCurves.curveB.points, count: Int(settings.gradationCurves.curveB.count))),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }
        
        encoder.setComputePipelineState(pipelineState)
        encoder.setTexture(outTexture, index: 0)
        
        var paramsCopy = params
        encoder.setBytes(&paramsCopy, length: MemoryLayout<ComputeLUTParams>.size, index: 0)
        
        encoder.setTexture(curveX, index: 1)
        encoder.setTexture(curveL, index: 2)
        encoder.setTexture(curveR, index: 3)
        encoder.setTexture(curveG, index: 4)
        encoder.setTexture(curveB, index: 5)
        
        let threadgroupSize = MTLSize(width: 8, height: 8, depth: 8)
        let threadgroups = MTLSize(width: (dimension + threadgroupSize.width - 1) / threadgroupSize.width,
                                   height: (dimension + threadgroupSize.height - 1) / threadgroupSize.height,
                                   depth: (dimension + threadgroupSize.depth - 1) / threadgroupSize.depth)
        
        encoder.dispatchThreadgroups(threadgroups, threadsPerThreadgroup: threadgroupSize)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        guard commandBuffer.status == .completed else {
            if let error = commandBuffer.error {
                print("[MetalColorLUTBuilder] GPU command failed: \(error)")
            }
            return nil
        }
        
        return readBack(texture: outTexture)
    }
    
    private func create3DTexture() -> MTLTexture? {
        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .rgba32Float
        desc.width = dimension
        desc.height = dimension
        desc.depth = dimension
        desc.usage = [.shaderWrite, .shaderRead]
        return device.makeTexture(descriptor: desc)
    }
    
    private func createCurveTexture(_ data: [Float]) -> MTLTexture? {
        guard !data.isEmpty else { return nil }
        let desc = MTLTextureDescriptor()
        desc.textureType = .type1D
        desc.pixelFormat = .r32Float
        desc.width = data.count
        desc.height = 1
        desc.depth = 1
        desc.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        texture.replace(region: MTLRegionMake1D(0, data.count), mipmapLevel: 0, withBytes: data, bytesPerRow: data.count * 4)
        return texture
    }
    
    private func readBack(texture: MTLTexture) -> ColorLUT? {
        var cubeData = [Float](repeating: 0, count: dimension * dimension * dimension * 4)
        
        texture.getBytes(&cubeData,
                         bytesPerRow: dimension * 4 * MemoryLayout<Float>.size,
                         bytesPerImage: dimension * dimension * 4 * MemoryLayout<Float>.size,
                         from: MTLRegionMake3D(0, 0, 0, dimension, dimension, dimension),
                         mipmapLevel: 0,
                         slice: 0)
        
        let data = cubeData.withUnsafeBufferPointer { buffer in
            Data(buffer: buffer)
        }
        
        return ColorLUT(dimension: dimension, data: data, texture: texture)
    }
}
