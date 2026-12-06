import Foundation

/// Measured MOVariant (the class struct 0x672210, superclass
/// VariantBase, instanceSize 48, the classref slot 0x669840):
/// the variant model object. The instance cluster (the 206
/// measured labels) stays unported; this milestone carries the
/// measured class-side key tables the FilterKey serializable
/// mapping rides on.
public class MOVariant: VariantBase {

    /// Measured +[MOVariant undoActionNameDict] (0x183680): the
    /// one-liner over the global 0x68e1c8 (the +initialize
    /// cluster 0x17e2a0 builds it - UNPORTED, the stand answers
    /// the empty table; the FilterKey _displayValueForModelKey:
    /// fallback rides on it).
    public static func undoActionNameDict() -> [String: String] {
        [:]
    }

    /// Measured +[MOVariant(Defaults) modelKeysForImgCoreKeys]
    /// (0x8ddfc): the once-static (the sentinel 0x68dca8, the
    /// cache 0x68dcb0) - the block 0x8de2c answers
    /// [[NSDictionary alloc] initWithDictionary:] over the
    /// NSConstantDictionary 0x604b88 - the 77-entry ImgCore
    /// key table (ImgCore key -> model key; the tail's two
    /// entries are the measured inversions over the caption
    /// and copyright slots).
    public static func modelKeysForImgCoreKeys() -> [String: String] {
        imgCoreKeys
    }

    /// Measured +[MOVariant(Defaults)
    /// modelKeysForLegacyImgCoreKeys] (0x8de64): the
    /// once-static (the sentinel 0x68dcb8, the cache
    /// 0x68dcc0) over the NSConstantDictionary 0x604bb0 - the
    /// 14-entry legacy ImgCore key table.
    public static func modelKeysForLegacyImgCoreKeys() -> [String: String] {
        legacyImgCoreKeys
    }

    /// The measured constant dictionary 0x604b88 (count 77,
    /// the key array 0x600050, the value array 0x6002b8).
    static let imgCoreKeys: [String: String] = [
        "IB_F_EXP_SHUTTERSPEED": "exp_shutterspeed",
        "IB_F_PIXELHEIGHT": "pixelHeight",
        "IB_F_PIXELWIDTH": "pixelWidth",
        "IB_I_BASIC_RATING": "basic_rating",
        "IB_I_EXP_DRIVEMODE": "exp_drivemode",
        "IB_I_EXP_EXPOSUREMODE": "exp_exposuremode",
        "IB_I_EXP_EXPOSUREPROG": "exp_exposureprog",
        "IB_I_EXP_FLASHMODE": "exp_flashmode",
        "IB_I_EXP_METERINGMODE": "exp_meteringmode",
        "IB_I_EXP_WHITEBALANCE": "exp_whitebalance",
        "IB_I_HEIGHT": "height",
        "IB_I_ISO": "iso",
        "IB_I_MULTISHOT_COUNT": "multishot_count",
        "IB_I_MULTISHOT_TOTAL": "multishot_total",
        "IB_I_MULTISHOT_TYPE": "multishot_type",
        "IB_I_WIDTH": "width",
        "IB_S_BASIC_URGENCY": "color_tag_index",
        "IB_S_CAMERA_FIRMWARE": "camera_firmware",
        "IB_S_CAMERA_LENS": "camera_lens",
        "IB_S_CAMERA_MAKE": "camera_make",
        "IB_S_CAMERA_MODEL": "camera_model",
        "IB_S_CAMERA_OWNER": "camera_owner",
        "IB_S_CAMERA_SERIAL": "camera_serial",
        "IB_S_CAMERA_SOFTWARE": "camera_software",
        "IB_S_CONTACT_ADDRESS": "contact_address",
        "IB_S_CONTACT_CITY": "contact_city",
        "IB_S_CONTACT_COUNTRY": "contact_country",
        "IB_S_CONTACT_CREATOR": "contact_creator",
        "IB_S_CONTACT_CREATORSTITLE": "contact_creatorstitle",
        "IB_S_CONTACT_EMAILS": "contact_emails",
        "IB_S_CONTACT_PHONES": "contact_phones",
        "IB_S_CONTACT_POSTALCODE": "contact_postalcode",
        "IB_S_CONTACT_STATE_PROVINCE": "contact_state_province",
        "IB_S_CONTACT_WEBSITES": "contact_websites",
        "IB_S_CONTENT_CATEGORY": "content_category",
        "IB_S_CONTENT_DESCRIPTION": "content_description",
        "IB_S_CONTENT_DESCRIPTIONWRITER": "content_descriptionwriter",
        "IB_S_CONTENT_HEADLINE": "content_headline",
        "IB_S_CONTENT_KEYWORDS": "content_keywords",
        "IB_S_CONTENT_SUBJECTCODE": "content_subjectcode",
        "IB_S_CONTENT_SUPPLEMENTALCATEGORIES": "content_supplementalcategories",
        "IB_S_DISPLAYNAME": "cameraDisplayName",
        "IB_S_EXP_COLORSPACE": "exp_colorspace",
        "IB_S_EXP_DATE": "exp_date",
        "IB_S_EXP_DIMENSIONS": "exp_dimensions",
        "IB_S_EXP_EXPOSURECOMPENSATION": "exp_exposurecompensation",
        "IB_S_EXP_FLASHCOMPENSATION": "exp_flashcompensation",
        "IB_S_EXP_FORMAT": "exp_format",
        "IB_S_FILE_SIZE": "file_size",
        "IB_S_GETTY_ORIGINALFILENAME": "getty_originalfilename",
        "IB_S_GETTY_PARENTMEID": "getty_parentmeid",
        "IB_S_GETTY_PERSONALITY": "getty_personality",
        "IB_S_GPS_ALTITUDE": "gps_altitude",
        "IB_S_GPS_LATITUDE": "gps_latitude",
        "IB_S_GPS_LONGITUDE": "gps_longitude",
        "IB_S_IMAGE_CITY": "image_city",
        "IB_S_IMAGE_COUNTRY": "image_country",
        "IB_S_IMAGE_DATECREATED": "image_datecreated",
        "IB_S_IMAGE_INTELLECTUALGENRE": "image_intellectualgenre",
        "IB_S_IMAGE_ISOCOUNTRYCODE": "image_isocountrycode",
        "IB_S_IMAGE_LOCATION": "image_location",
        "IB_S_IMAGE_SCENE": "image_scene",
        "IB_S_IMAGE_STATE": "image_state",
        "IB_S_MULTISHOT_SEQUENCEID": "multishot_sequenceid",
        "IB_S_MULTISHOT_SEQUENCEINFO": "multishot_info",
        "IB_S_PRODUCTID": "productID",
        "IB_S_STATUS_COPYRIGHTNOTICE": "status_copyrightnotice",
        "IB_S_STATUS_INSTRUCTIONS": "status_instructions",
        "IB_S_STATUS_JOBIDENTIFIER": "status_jobidentifier",
        "IB_S_STATUS_PROVIDER": "status_provider",
        "IB_S_STATUS_SOURCE": "status_source",
        "IB_S_STATUS_TITLE": "status_title",
        "IB_S_STATUS_URL": "status_url",
        "IB_S_STATUS_USAGETERMS": "status_usageterms",
        "IB_S_VENDOR_WHITEBALANCE": "vendor_whitebalance",
        "exp_aperture": "IB_S_BASIC_CAPTION",
        "exp_focallength": "IB_S_BASIC_COPYRIGHT",
    ]

    /// The measured constant dictionary 0x604bb0 (count 14,
    /// the key array 0x600520, the value array 0x600590) - the
    /// tail carries the measured description->total and
    /// copyrightnotice->numProcessed inversions.
    static let legacyImgCoreKeys: [String: String] = [
        "IB_S_BASIC_FILENAME": "basic_filename",
        "IB_S_BASIC_RATING": "basic_rating",
        "IB_S_EXP_APERTURE": "exp_aperture",
        "IB_S_EXP_DRIVEMODE": "exp_drivemode",
        "IB_S_EXP_EXPOSUREMODE": "exp_exposuremode",
        "IB_S_EXP_EXPOSUREPROG": "exp_exposureprog",
        "IB_S_EXP_FLASHMODE": "exp_flashmode",
        "IB_S_EXP_FOCALLENGTH": "exp_focallength",
        "IB_S_EXP_ISO": "iso",
        "IB_S_EXP_METERINGMODE": "exp_meteringmode",
        "IB_S_EXP_SHUTTERSPEED": "exp_shutterspeed",
        "IB_S_EXP_WHITEBALANCE": "exp_whitebalance",
        "content_description": "total",
        "status_copyrightnotice": "numProcessed",
    ]
}
