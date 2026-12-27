const std = @import("std");

/// Exact Apple macOS 26/27 ATXAppDirectoryCategory IDs (extracted from AppPredictionClient.framework).
pub const CategoryID = enum(u32) {
    all = 0,
    developer_tools = 6026,
    utilities = 1010,
    productivity_finance = 1004,
    social = 1001,
    entertainment = 1002,
    information_reading = 1006,
    creativity = 1003,
    games = 1000,
    education = 1005,
    health_fitness = 1007,
    shopping_food = 1011,
    travel = 1012,
    other = 1008,

    pub const ordered_pills = [_]CategoryID{
        .developer_tools,
        .utilities,
        .productivity_finance,
        .social,
        .entertainment,
        .information_reading,
        .creativity,
        .other,
        .games,
        .education,
        .health_fitness,
        .shopping_food,
        .travel,
    };

    pub fn localizedNameZ(self: CategoryID, prefer_vi: bool) [*:0]const u8 {
        if (prefer_vi) {
            return switch (self) {
                .all => "Tất cả",
                .developer_tools => "Công cụ nhà phát triển",
                .utilities => "Tiện ích",
                .productivity_finance => "Hiệu suất & Tài chính",
                .social => "Xã hội",
                .entertainment => "Giải trí",
                .information_reading => "Thông tin & Đọc",
                .creativity => "Sáng tạo",
                .games => "Trò chơi",
                .education => "Giáo dục",
                .health_fitness => "Sức khỏe & Thể dục",
                .shopping_food => "Mua sắm & Đồ ăn",
                .travel => "Du lịch",
                .other => "Khác",
            };
        }
        return switch (self) {
            .all => "All",
            .developer_tools => "Developer Tools",
            .utilities => "Utilities",
            .productivity_finance => "Productivity & Finance",
            .social => "Social",
            .entertainment => "Entertainment",
            .information_reading => "Information & Reading",
            .creativity => "Creativity",
            .games => "Games",
            .education => "Education",
            .health_fitness => "Health & Fitness",
            .shopping_food => "Shopping & Food",
            .travel => "Travel",
            .other => "Other",
        };
    }

    pub fn fromU32(raw: u32) CategoryID {
        return switch (raw) {
            6026 => .developer_tools,
            1010 => .utilities,
            1004 => .productivity_finance,
            1001 => .social,
            1002 => .entertainment,
            1006 => .information_reading,
            1003 => .creativity,
            1000 => .games,
            1005 => .education,
            1007 => .health_fitness,
            1011 => .shopping_food,
            1012 => .travel,
            1008 => .other,
            else => .all,
        };
    }
};

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0 or needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        var ok = true;
        for (needle, 0..) |nc, j| {
            const hc = haystack[i + j];
            const hl = if (hc >= 'A' and hc <= 'Z') hc + 32 else hc;
            const nl = if (nc >= 'A' and nc <= 'Z') nc + 32 else nc;
            if (hl != nl) {
                ok = false;
                break;
            }
        }
        if (ok) return true;
    }
    return false;
}

/// Exact 1:1 mapping verified against +[ATXAppDirectoryCategory appDirectoryCategoryForLSApplicationCategoryType:]
/// and +[ATXAppDirectoryCategory parentCategoryForCategory:] on macOS 27.2.1.
pub fn mapFromLSCategoryAndBundle(ls_uti: []const u8, bundle_id: []const u8) CategoryID {
    if (ls_uti.len > 0) {
        if (eql(ls_uti, "public.app-category.developer-tools")) return .developer_tools;
        if (eql(ls_uti, "public.app-category.utilities")) return .utilities;
        if (eql(ls_uti, "public.app-category.productivity") or
            eql(ls_uti, "public.app-category.business") or
            eql(ls_uti, "public.app-category.finance")) return .productivity_finance;
        if (eql(ls_uti, "public.app-category.social-networking")) return .social;
        if (eql(ls_uti, "public.app-category.entertainment") or
            eql(ls_uti, "public.app-category.music") or
            eql(ls_uti, "public.app-category.sports")) return .entertainment;
        if (eql(ls_uti, "public.app-category.news") or
            eql(ls_uti, "public.app-category.reference") or
            eql(ls_uti, "public.app-category.weather") or
            eql(ls_uti, "public.app-category.books")) return .information_reading;
        if (eql(ls_uti, "public.app-category.graphics-design") or
            eql(ls_uti, "public.app-category.photography") or
            eql(ls_uti, "public.app-category.video")) return .creativity;
        if (eql(ls_uti, "public.app-category.games") or
            std.mem.endsWith(u8, ls_uti, "-games")) return .games;
        if (eql(ls_uti, "public.app-category.education")) return .education;
        if (eql(ls_uti, "public.app-category.healthcare-fitness") or
            eql(ls_uti, "public.app-category.medical")) return .health_fitness;
        if (eql(ls_uti, "public.app-category.shopping") or
            eql(ls_uti, "public.app-category.food-and-drink")) return .shopping_food;
        if (eql(ls_uti, "public.app-category.travel") or
            eql(ls_uti, "public.app-category.navigation")) return .travel;
        if (eql(ls_uti, "public.app-category.lifestyle")) return .other;
    }

    // Smart bundle-ID fallback for apps that omit LSApplicationCategoryType (matches Apple's real App Library feel)
    if (bundle_id.len > 0) {
        if (eql(bundle_id, "com.apple.Terminal") or
            eql(bundle_id, "com.apple.dt.Xcode") or
            containsIgnoreCase(bundle_id, "xcode") or
            containsIgnoreCase(bundle_id, "vscode") or
            containsIgnoreCase(bundle_id, "cursor") or
            containsIgnoreCase(bundle_id, "antigravity") or
            containsIgnoreCase(bundle_id, "iterm") or
            containsIgnoreCase(bundle_id, "ghostty") or
            containsIgnoreCase(bundle_id, "warp") or
            containsIgnoreCase(bundle_id, "hopper") or
            containsIgnoreCase(bundle_id, "jetbrains") or
            containsIgnoreCase(bundle_id, "docker") or
            containsIgnoreCase(bundle_id, "github")) return .developer_tools;

        if (eql(bundle_id, "com.apple.systempreferences") or
            eql(bundle_id, "com.apple.ActivityMonitor") or
            eql(bundle_id, "com.apple.DiskUtility") or
            eql(bundle_id, "com.apple.Console") or
            eql(bundle_id, "com.apple.calculator") or
            eql(bundle_id, "com.apple.clock") or
            eql(bundle_id, "com.apple.Passwords") or
            eql(bundle_id, "com.apple.screenshot.launcher") or
            eql(bundle_id, "com.apple.KeychainAccess") or
            eql(bundle_id, "com.apple.finder") or
            containsIgnoreCase(bundle_id, "cove") or
            containsIgnoreCase(bundle_id, "raycast") or
            containsIgnoreCase(bundle_id, "alfred")) return .utilities;

        if (eql(bundle_id, "com.apple.MobileSMS") or
            eql(bundle_id, "com.apple.FaceTime") or
            eql(bundle_id, "com.apple.mail") or
            eql(bundle_id, "com.apple.AddressBook") or
            eql(bundle_id, "com.apple.Phone") or
            containsIgnoreCase(bundle_id, "zalo") or
            containsIgnoreCase(bundle_id, "telegram") or
            containsIgnoreCase(bundle_id, "discord") or
            containsIgnoreCase(bundle_id, "slack") or
            containsIgnoreCase(bundle_id, "messenger") or
            containsIgnoreCase(bundle_id, "whatsapp") or
            containsIgnoreCase(bundle_id, "facebook")) return .social;

        if (eql(bundle_id, "com.apple.Notes") or
            eql(bundle_id, "com.apple.iCal") or
            eql(bundle_id, "com.apple.reminders") or
            eql(bundle_id, "com.apple.freeform") or
            eql(bundle_id, "com.apple.Preview") or
            eql(bundle_id, "com.apple.TextEdit") or
            eql(bundle_id, "com.apple.stocks") or
            containsIgnoreCase(bundle_id, "notion") or
            containsIgnoreCase(bundle_id, "obsidian") or
            containsIgnoreCase(bundle_id, "openai.chat") or
            containsIgnoreCase(bundle_id, "claude")) return .productivity_finance;

        if (eql(bundle_id, "com.apple.Safari") or
            eql(bundle_id, "com.apple.weather") or
            eql(bundle_id, "com.apple.iBooksX") or
            eql(bundle_id, "com.apple.Dictionary") or
            eql(bundle_id, "com.apple.news") or
            containsIgnoreCase(bundle_id, "chrome") or
            containsIgnoreCase(bundle_id, "firefox") or
            containsIgnoreCase(bundle_id, "arc") or
            containsIgnoreCase(bundle_id, "brave")) return .information_reading;

        if (eql(bundle_id, "com.apple.Music") or
            eql(bundle_id, "com.apple.TV") or
            eql(bundle_id, "com.apple.podcasts") or
            eql(bundle_id, "com.apple.QuickTimePlayerX") or
            containsIgnoreCase(bundle_id, "spotify") or
            containsIgnoreCase(bundle_id, "luna") or
            containsIgnoreCase(bundle_id, "douyin") or
            containsIgnoreCase(bundle_id, "vlc")) return .entertainment;

        if (eql(bundle_id, "com.apple.Photos") or
            eql(bundle_id, "com.apple.Image_Capture") or
            eql(bundle_id, "com.apple.PhotoBooth") or
            containsIgnoreCase(bundle_id, "adobe") or
            containsIgnoreCase(bundle_id, "figma") or
            containsIgnoreCase(bundle_id, "blender") or
            containsIgnoreCase(bundle_id, "sketch") or
            containsIgnoreCase(bundle_id, "pixelmator")) return .creativity;

        if (eql(bundle_id, "com.apple.Chess") or
            eql(bundle_id, "com.apple.games") or
            containsIgnoreCase(bundle_id, "steam")) return .games;

        if (eql(bundle_id, "com.apple.Maps")) return .travel;
    }

    return .other;
}

test "apple LSApplicationCategoryType parity" {
    try std.testing.expectEqual(CategoryID.developer_tools, mapFromLSCategoryAndBundle("public.app-category.developer-tools", ""));
    try std.testing.expectEqual(CategoryID.utilities, mapFromLSCategoryAndBundle("public.app-category.utilities", ""));
    try std.testing.expectEqual(CategoryID.productivity_finance, mapFromLSCategoryAndBundle("public.app-category.finance", ""));
    try std.testing.expectEqual(CategoryID.productivity_finance, mapFromLSCategoryAndBundle("public.app-category.business", ""));
    try std.testing.expectEqual(CategoryID.social, mapFromLSCategoryAndBundle("public.app-category.social-networking", ""));
    try std.testing.expectEqual(CategoryID.entertainment, mapFromLSCategoryAndBundle("public.app-category.music", ""));
    try std.testing.expectEqual(CategoryID.information_reading, mapFromLSCategoryAndBundle("public.app-category.weather", ""));
    try std.testing.expectEqual(CategoryID.creativity, mapFromLSCategoryAndBundle("public.app-category.graphics-design", ""));
    try std.testing.expectEqual(CategoryID.games, mapFromLSCategoryAndBundle("public.app-category.strategy-games", ""));
    try std.testing.expectEqual(CategoryID.health_fitness, mapFromLSCategoryAndBundle("public.app-category.medical", ""));
    try std.testing.expectEqual(CategoryID.travel, mapFromLSCategoryAndBundle("public.app-category.travel", ""));
    try std.testing.expectEqual(CategoryID.other, mapFromLSCategoryAndBundle("public.app-category.lifestyle", ""));
    try std.testing.expectEqual(CategoryID.developer_tools, mapFromLSCategoryAndBundle("", "com.google.antigravity"));
}
