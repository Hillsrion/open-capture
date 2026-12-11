import Foundation

let nativeLayerColumnsByToolKey = [
    "ZICC_PROFILE": "ZICCPROFILE", "ZTONE_CURVE": "ZFILMCURVE",
    "ZBW_ST_HL_HUE": "ZBWLIGHTTONEHUE", "ZBW_ST_HL_SAT": "ZBWLIGHTTONESATURATION",
    "ZBW_ST_SH_HUE": "ZBWDARKTONEHUE", "ZBW_ST_SH_SAT": "ZBWDARKTONESATURATION",
    "ZCLARITY_AMOUNT": "ZCLARITY", "ZCLARITY_METHOD": "ZCLARITYMETHOD", "ZSTRUCTURE_AMOUNT": "ZCLARITYSTRUCTURE",
    "ZDEHAZE_AMOUNT": "ZDEHAZEAMOUNT", "ZFILM_GRAIN_AMOUNT": "ZFILMGRAINAMOUNT",
    "ZFILM_GRAIN_DENSITY": "ZFILMGRAINDENSITY", "ZFILM_GRAIN_GRANULARITY": "ZFILMGRAINGRANULARITY",
    "ZFILM_GRAIN_TYPE": "ZFILMGRAINTYPE", "ZKEYSTONE_AMOUNT": "ZGEOMETRYKEYSTONEAMOUNT",
    "ZKEYSTONE_ASPECT": "ZGEOMETRYKEYSTONEASPECT", "ZKEYSTONE_FOCALLENGTH": "ZGEOMETRYKEYSTONEFOCALLENGTH",
    "ZKEYSTONE_SKEW": "ZGEOMETRYKEYSTONESKEW", "ZKEYSTONE_TILTX": "ZGEOMETRYKEYSTONETILTX",
    "ZKEYSTONE_TILTY": "ZGEOMETRYKEYSTONETILTY", "ZNR_COLOR": "ZCNRAMOUNT", "ZNR_DETAILS": "ZNOISEDETAILSAMOUNT",
    "ZNR_LUMINANCE": "ZNOISEREDUCTIONAMOUNT", "ZNR_SINGLE_PIXEL": "ZCLEANLONGEXPOSUREAMOUNT",
    "ZSHARP_AMOUNT": "ZUSMAMOUNT", "ZSHARP_HALO": "ZUSMHALOCONTROL", "ZSHARP_RADIUS": "ZUSMRADIUS",
    "ZSHARP_THRESHOLD": "ZUSMTHRESHOLD",
    "ZHIGHLIGHTS": "ZHIGHLIGHTRECOVERY", "ZSHADOWS": "ZSHADOWRECOVERY",
    "ZWHITES": "ZWHITERECOVERY", "ZBLACKS": "ZBLACKRECOVERY",
    "ZBW_ENABLED": "ZBWENABLED", "ZBW_RED": "ZBWRED", "ZBW_YELLOW": "ZBWYELLOW",
    "ZBW_GREEN": "ZBWGREEN", "ZBW_CYAN": "ZBWCYAN", "ZBW_BLUE": "ZBWBLUE", "ZBW_MAGENTA": "ZBWMAGENTA"
]

private func layerValue(_ properties: [String: Any], key: String) -> Any? {
    properties[key] ?? nativeLayerColumnsByToolKey[key].flatMap { properties[$0] }
}

/// Reconstructed Base class for Image settings in ModelCore.
/// This class handles the actual raw settings and persistency.
public class MCImage: NSObject {
    public var settings: [String: Any] = [:]
    
    public init(dictionary: [String: Any]) {
        self.settings = dictionary
        super.init()
    }
    
    public func objectForKey(_ key: String) -> Any? {
        return settings[key]
    }
}

/// Reconstructed Base class for Adjustment Layers in ModelCore.
public class MCAdjLayer: NSObject {
    public var properties: [String: Any] = [:]
    public var layerKey: String?
    
    public init(dictionary: [String: Any]) {
        self.properties = dictionary
        super.init()
    }
    
    public func objectForKey(_ key: String) -> Any? {
        layerValue(properties, key: key)
    }
    
    public func setObject(_ object: Any?, forKey key: String) {
        if let object = object {
            properties[key] = object
        } else {
            properties.removeValue(forKey: key)
        }
    }
}

public class MCSidecarsTracker: NSObject {
    // Stub for tracking sidecar changes
}

/// Reconstructed Base class for Variant settings in ModelCore.
/// Handles the layer stack, styles, and non-destructive adjustments.
public class MCVariant: NSObject {
    public var properties: [String: Any] = [:]
    public var layers: [MCAdjLayer] = []
    
    public init(dictionary: [String: Any]) {
        self.properties = dictionary
        super.init()
    }
    
    public static func variantWithDictionary(_ dictionary: [String: Any]) -> MCVariant {
        return MCVariant(dictionary: dictionary)
    }
    
    public func cloneWithDictionary(_ dictionary: [String: Any]) -> MCVariant {
        let clone = MCVariant(dictionary: dictionary)
        clone.layers = self.layers
        return clone
    }
    
    public func objectForKey(_ key: String) -> Any? {
        layerValue(properties, key: key)
    }
    
    public func objectForKeyedSubscript(_ key: String) -> Any? {
        objectForKey(key)
    }
    
    public func setObject(_ object: Any?, forKey key: String) {
        if let object = object {
            properties[key] = object
        } else {
            properties.removeValue(forKey: key)
        }
    }
    
    public func variantByAddingStyle(_ style: Any, sidecarsTracker: MCSidecarsTracker? = nil) -> MCVariant {
        let newVariant = cloneWithDictionary(self.properties)
        // Style merge logic here
        return newVariant
    }
    
    public func layerObjectForLayerKey(_ key: String, sidecarsTracker: MCSidecarsTracker? = nil) -> MCAdjLayer? {
        return layers.first { $0.layerKey == key }
    }
}

/// Reconstructed Base class for Export Recipes in ModelCore.
public class MCRecipe: NSObject {
    public var properties: [String: Any] = [:]
    
    public init(dictionary: [String: Any]) {
        self.properties = dictionary
        super.init()
    }
    
    public func objectForKey(_ key: String) -> Any? {
        return properties[key]
    }
    
    public func setObject(_ object: Any?, forKey key: String) {
        if let object = object {
            properties[key] = object
        } else {
            properties.removeValue(forKey: key)
        }
    }
    
    public static func allKeys() -> [String] {
        return [
            "MCRecipeKeyRecipeEnabled",
            "MCRecipeKeyRecipeName",
            "MCRecipeKeyRecipeSortIndex",
            "MCRecipeKeyRecipeUniqueIdentifier",
            "MCRecipeKeyRecipeVersion",
            "MCRecipeKeyFileFormat",
            "MCRecipeKeyFileName",
            "MCRecipeKeyJpegQuality",
            "MCRecipeKeyDestinationRootFolder",
            "MCRecipeKeyDestinationRootFolderPath",
            "MCRecipeKeyDestinationSubFolder",
            "MCRecipeKeyICCOutputProfile",
            "MCRecipeKeyScalingMethod",
            "MCRecipeKeyScalingFixed",
            "MCRecipeKeyScalingWidth",
            "MCRecipeKeyScalingHeight",
            "MCRecipeKeyScalingLongEdge",
            "MCRecipeKeyScalingShortEdge",
            "MCRecipeKeyScalingSize",
            "MCRecipeKeyScalingWidthByHeight",
            "MCRecipeKeyScalingNeverUpscale",
            "MCRecipeKeyResolution",
            "MCRecipeKeyResolutionUnit",
            "MCRecipeKeyTiffBitDepth",
            "MCRecipeKeyTiffCompressionMethod",
            "MCRecipeKeyMetadataIncludeAllOther",
            "MCRecipeKeyMetadataIncludeCopyright",
            "MCRecipeKeyMetadataIncludeGPS",
            "MCRecipeKeyMetadataIncludeCameraData",
            "MCRecipeKeyMetadataIncludeKeywords",
            "MCRecipeKeyMetadataIncludeRating",
            "MCRecipeKeyProcessedFileOverwriteAction",
            "MCRecipeKeyProcessQuality",
            "MCRecipeKeyIncludeOverlay",
            "MCRecipeKeyWatermarkType",
            "MCRecipeKeyWatermarkText",
            "MCRecipeKeyWatermarkTextOpacity",
            "MCRecipeKeyWatermarkTextScale",
            "MCRecipeKeyWatermarkTextPlacementH",
            "MCRecipeKeyWatermarkTextPlacementV",
            "MCRecipeKeyWatermarkImageFilePath",
            "MCRecipeKeyWatermarkImageOpacity",
            "MCRecipeKeyWatermarkImageScale",
            "MCRecipeKeyWatermarkImagePlacementH",
            "MCRecipeKeyWatermarkImagePlacementV",
            "MCRecipeKeyWatermarkFontName",
            "MCRecipeKeyWatermarkFontSize"
        ]
    }

    public func cloneWithRecipe() -> MCRecipe {
        MCRecipe(dictionary: properties)
    }

    public func recipeToString() -> String? {
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: properties,
            format: .xml,
            options: 0
        ) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func recipeFromString(_ string: String) -> MCRecipe? {
        guard let data = string.data(using: .utf8),
              let dictionary = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ) as? [String: Any] else {
            return nil
        }
        return MCRecipe(dictionary: dictionary)
    }
}
