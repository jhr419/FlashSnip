// FlashSnip • modified from macshot (GPL-3.0) on 2026-12-30. See NOTICE.md.
enum BuildVariant {
    #if OFFLINE
    static let isOffline = true
    static let displayName = "FlashSnip"
    #else
    static let isOffline = false
    static let displayName = "FlashSnip"
    #endif
}
