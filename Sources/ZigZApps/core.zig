const std = @import("std");
const c = std.c;
const categories = @import("categories.zig");
const unicode_fold = @import("unicode_fold.zig");
const frecency = @import("frecency.zig");
const spring = @import("spring.zig");
const gesture = @import("gesture.zig");

extern "c" fn time(tloc: ?*i64) i64;

const CategoryID = categories.CategoryID;

pub const MAX_APPS: usize = 512;
pub const MAX_CATS: usize = CategoryID.ordered_pills.len;
pub const MAX_SUGGESTED: usize = 7;

const FOLDED_ARENA_CAP: usize = 28 * 1024;
const ACR_ARENA_CAP: usize = 4 * 1024;
const COLD_STR_ARENA_CAP: usize = 72 * 1024;

const FLAG_RUNNING: u8 = 1 << 0;
const FLAG_SAME_ENG_DISP: u8 = 1 << 1;

/// L1-cache-optimized 32-byte hot search record per app (100 apps = 3.2 KiB -> 50 cache lines!).
/// `name_mask` covers ONLY display + english names (never polluted by `com.apple.*` bundle IDs!).
const HotEntry = struct {
    name_mask: u64,
    bundle_mask: u32,
    disp_off: u16,
    eng_off: u16,
    bundle_off: u16,
    acr_disp_off: u16,
    acr_eng_off: u16,
    disp_len: u8,
    eng_len: u8,
    bundle_len: u8,
    acr_disp_len: u8,
    acr_eng_len: u8,
    flags: u8,
    category_u16: u16,
    frecency_bonus: i16,
};

comptime {
    if (@sizeOf(HotEntry) != 32) @compileError("HotEntry must stay compact 32 bytes for L1 cache");
}

/// Cold display/path metadata packed tightly into `cold_str_arena` (zero wasted zero-padded buffers!).
const ColdEntry = struct {
    bundle_hash: u64,
    last_launch_sec: i64,
    path_off: u32,
    bundle_id_off: u32,
    display_off: u32,
    english_off: u32,
    launch_count: u32,
    display_len: u16,
    english_len: u16,
    bundle_id_len: u16,
    category_u16: u16,
};

pub const ZAAppRecordView = extern struct {
    app_id: u32,
    category_id: u32,
    path: [*:0]const u8,
    bundle_id: [*:0]const u8,
    display_name: [*:0]const u8,
    english_name: [*:0]const u8,
    launch_count: u32,
    last_launch_sec: i64,
    is_running: bool,
};

pub const ZACategoryPillView = extern struct {
    category_id: u32,
    title: [*:0]const u8,
    app_count: u32,
};

pub const ZAQueryResult = extern struct {
    is_search_mode: bool,
    app_store_fallback: bool,
    suggested_count: u32,
    suggested_indices: [*]const u32,
    item_count: u32,
    item_indices: [*]const u32,
    top_match_index: u32,
    inline_completion: [*:0]const u8,
    completion_action: [*:0]const u8,
};

const ScoredIdx = struct {
    idx: u32,
    score: i32,
};

/// Single-cycle 64-bit byte-presence bloom mask (guaranteed ZERO false negatives!).
inline fn charBit(b: u8) u6 {
    if (b >= 'a' and b <= 'z') return @intCast(b - 'a'); // 0..25
    if (b >= '0' and b <= '9') return @intCast(26 + (b - '0')); // 26..35
    if (b == ' ') return 36;
    if (b == '.') return 37;
    return @intCast(38 + (b % 26)); // 38..63 (high UTF-8 & symbols)
}

inline fn computeCharMask(s: []const u8) u64 {
    var m: u64 = 0;
    for (s) |b| {
        m |= (@as(u64, 1) << charBit(b));
    }
    return m;
}

inline fn foldMask32(m: u64) u32 {
    return @truncate(m | (m >> 32));
}

pub const ZACore = struct {
    // Compact L1-friendly SoA arrays (~145 KiB total instead of 1,850 KiB!)
    hot: [MAX_APPS]HotEntry = undefined,
    cold: [MAX_APPS]ColdEntry = undefined,
    hot_tmp: [MAX_APPS]HotEntry = undefined,
    cold_tmp: [MAX_APPS]ColdEntry = undefined,

    folded_arena: [FOLDED_ARENA_CAP]u8 = undefined,
    folded_used: usize = 0,

    acr_arena: [ACR_ARENA_CAP]u8 = undefined,
    acr_used: usize = 0,

    cold_str_arena: [COLD_STR_ARENA_CAP]u8 = undefined,
    cold_str_used: usize = 0,

    app_count: usize = 0,
    prefer_vi: bool = false,
    suggested_dirty: bool = true,
    store: frecency.FrecencyStore = .{},

    // Non-empty category pills rebuilt once after app scan
    cat_ids: [MAX_CATS]CategoryID = undefined,
    cat_counts: [MAX_CATS]u32 = undefined,
    cat_count: usize = 0,

    // Precomputed zero-cost browse tables & zero-alloc query scratch buffers
    all_identity: [MAX_APPS]u32 = undefined,
    suggested_cache: [MAX_SUGGESTED]u32 = undefined,
    suggested_cache_count: u32 = 0,
    items_out: [MAX_APPS]u32 = undefined,
    scored_scratch: [MAX_APPS]ScoredIdx = undefined,
    completion_buf: [256]u8 = undefined,
    action_buf: [64]u8 = undefined,
    pinch_recognizer: gesture.PinchGestureRecognizer = .{},

    fn cstrSlice(ptr: ?[*:0]const u8) []const u8 {
        const p = ptr orelse return "";
        return std.mem.span(p);
    }

    fn allocFolded(self: *ZACore, src: []const u8) struct { off: u16, len: u8 } {
        const n: usize = @min(src.len, 255);
        if (self.folded_used + n > FOLDED_ARENA_CAP) return .{ .off = 0, .len = 0 };
        const off = self.folded_used;
        if (n > 0) @memcpy(self.folded_arena[off .. off + n], src[0..n]);
        self.folded_used += n;
        return .{ .off = @intCast(off), .len = @intCast(n) };
    }

    fn allocAcr(self: *ZACore, src: []const u8) struct { off: u16, len: u8 } {
        const n: usize = @min(src.len, 32);
        if (self.acr_used + n > ACR_ARENA_CAP) return .{ .off = 0, .len = 0 };
        const off = self.acr_used;
        if (n > 0) @memcpy(self.acr_arena[off .. off + n], src[0..n]);
        self.acr_used += n;
        return .{ .off = @intCast(off), .len = @intCast(n) };
    }

    fn allocColdStrZ(self: *ZACore, src: []const u8) struct { off: u32, len: u16 } {
        const max_n: usize = @min(src.len, 511);
        if (self.cold_str_used + max_n + 1 > COLD_STR_ARENA_CAP) {
            return .{ .off = 0, .len = 0 };
        }
        const off = self.cold_str_used;
        if (max_n > 0) @memcpy(self.cold_str_arena[off .. off + max_n], src[0..max_n]);
        self.cold_str_arena[off + max_n] = 0;
        self.cold_str_used += max_n + 1;
        return .{ .off = @intCast(off), .len = @intCast(max_n) };
    }

    inline fn foldedSlice(self: *const ZACore, off: u16, len: u8) []const u8 {
        const s: usize = off;
        return self.folded_arena[s .. s + len];
    }

    inline fn acrSlice(self: *const ZACore, off: u16, len: u8) []const u8 {
        const s: usize = off;
        return self.acr_arena[s .. s + len];
    }

    inline fn coldStrPtr(self: *const ZACore, off: u32) [*:0]const u8 {
        return @ptrCast(&self.cold_str_arena[off]);
    }

    inline fn coldStrSlice(self: *const ZACore, off: u32, len: u16) []const u8 {
        return self.cold_str_arena[off .. off + len];
    }

    pub fn beginRebuild(self: *ZACore) void {
        self.app_count = 0;
        self.cat_count = 0;
        self.folded_used = 0;
        self.acr_used = 0;
        // Reserve byte 0 as canonical empty "" C string
        self.cold_str_arena[0] = 0;
        self.cold_str_used = 1;
        self.suggested_dirty = true;
    }

    pub fn addApp(
        self: *ZACore,
        path: []const u8,
        bundle_id: []const u8,
        display_name: []const u8,
        english_name: []const u8,
        ls_cat_uti: []const u8,
        is_running: bool,
    ) bool {
        if (self.app_count >= MAX_APPS or path.len == 0) return false;

        const hash_key = if (bundle_id.len > 0) bundle_id else path;
        const h = unicode_fold.fnv1a64(hash_key);
        for (0..self.app_count) |i| {
            if (self.cold[i].bundle_hash == h) {
                if (is_running) self.hot[i].flags |= FLAG_RUNNING;
                return false;
            }
        }

        const eff_display = if (display_name.len > 0) display_name else basenameWithoutApp(path);
        const eff_english = if (english_name.len > 0) english_name else eff_display;

        var fd_buf: [192]u8 = undefined;
        const fd_len = unicode_fold.foldUtf8(eff_display, &fd_buf);
        const fd = fd_buf[0..fd_len];

        var fe_buf: [192]u8 = undefined;
        const fe_len = unicode_fold.foldUtf8(eff_english, &fe_buf);
        const fe = fe_buf[0..fe_len];
        const same_eng = std.mem.eql(u8, fd, fe);

        var fb_buf: [192]u8 = undefined;
        const fb_len = unicode_fold.foldUtf8(bundle_id, &fb_buf);
        const fb = fb_buf[0..fb_len];

        var ad_buf: [32]u8 = undefined;
        const ad_len = unicode_fold.extractAcronym(fd, &ad_buf);

        var ae_buf: [32]u8 = undefined;
        const ae_len = if (same_eng) 0 else unicode_fold.extractAcronym(fe, &ae_buf);

        const disp_a = self.allocFolded(fd);
        const eng_a = if (same_eng) disp_a else self.allocFolded(fe);
        const bun_a = self.allocFolded(fb);
        const ad_a = self.allocAcr(ad_buf[0..ad_len]);
        const ae_a = if (same_eng) ad_a else self.allocAcr(ae_buf[0..ae_len]);

        const path_c = self.allocColdStrZ(path);
        const bid_c = self.allocColdStrZ(bundle_id);
        const disp_c = self.allocColdStrZ(eff_display);
        const eng_c = if (std.mem.eql(u8, eff_display, eff_english)) disp_c else self.allocColdStrZ(eff_english);

        const cat = categories.mapFromLSCategoryAndBundle(ls_cat_uti, bundle_id);
        const cat_u16: u16 = @intCast(@intFromEnum(cat));

        var launch_cnt: u32 = 0;
        var last_sec: i64 = 0;
        if (self.store.lookup(h)) |rec| {
            launch_cnt = rec.launch_count;
            last_sec = rec.last_launch_sec;
        }

        const name_mask = computeCharMask(fd) | (if (same_eng) @as(u64, 0) else computeCharMask(fe));
        const bundle_mask = foldMask32(computeCharMask(fb));
        var flags: u8 = 0;
        if (is_running) flags |= FLAG_RUNNING;
        if (same_eng) flags |= FLAG_SAME_ENG_DISP;

        const idx = self.app_count;
        self.hot[idx] = .{
            .name_mask = name_mask,
            .bundle_mask = bundle_mask,
            .disp_off = disp_a.off,
            .eng_off = eng_a.off,
            .bundle_off = bun_a.off,
            .acr_disp_off = ad_a.off,
            .acr_eng_off = ae_a.off,
            .disp_len = disp_a.len,
            .eng_len = eng_a.len,
            .bundle_len = bun_a.len,
            .acr_disp_len = ad_a.len,
            .acr_eng_len = ae_a.len,
            .flags = flags,
            .category_u16 = cat_u16,
            .frecency_bonus = 0,
        };
        self.cold[idx] = .{
            .bundle_hash = h,
            .last_launch_sec = last_sec,
            .path_off = path_c.off,
            .bundle_id_off = bid_c.off,
            .display_off = disp_c.off,
            .english_off = eng_c.off,
            .launch_count = launch_cnt,
            .display_len = disp_c.len,
            .english_len = eng_c.len,
            .bundle_id_len = bid_c.len,
            .category_u16 = cat_u16,
        };
        self.app_count += 1;
        return true;
    }

    pub fn finishRebuild(self: *ZACore) void {
        const n = self.app_count;
        // Sort compact u16 indices (zero 1.8KB struct swaps!)
        var order: [MAX_APPS]u16 = undefined;
        for (0..n) |i| order[i] = @intCast(i);

        const SortCtx = struct {
            core: *const ZACore,
            fn lessThan(ctx: @This(), a: u16, b: u16) bool {
                const ha = &ctx.core.hot[a];
                const hb = &ctx.core.hot[b];
                const fa = ctx.core.foldedSlice(ha.disp_off, ha.disp_len);
                const fb = ctx.core.foldedSlice(hb.disp_off, hb.disp_len);
                const ord = std.mem.order(u8, fa, fb);
                if (ord != .eq) return ord == .lt;
                const ca = &ctx.core.cold[a];
                const cb = &ctx.core.cold[b];
                return std.mem.order(
                    u8,
                    ctx.core.coldStrSlice(ca.display_off, ca.display_len),
                    ctx.core.coldStrSlice(cb.display_off, cb.display_len),
                ) == .lt;
            }
        };
        std.mem.sort(u16, order[0..n], SortCtx{ .core = self }, SortCtx.lessThan);

        // Permute into contiguous sequential order for maximum L1 hardware prefetcher throughput
        for (0..n) |i| {
            const src = order[i];
            self.hot_tmp[i] = self.hot[src];
            self.cold_tmp[i] = self.cold[src];
            self.all_identity[i] = @intCast(i);
        }
        if (n > 0) {
            @memcpy(self.hot[0..n], self.hot_tmp[0..n]);
            @memcpy(self.cold[0..n], self.cold_tmp[0..n]);
        }

        // Rebuild non-empty category pills in Apple Apps.app order
        self.cat_count = 0;
        for (CategoryID.ordered_pills) |cid| {
            const cid_u16: u16 = @intCast(@intFromEnum(cid));
            var count: u32 = 0;
            for (0..n) |i| {
                if (self.hot[i].category_u16 == cid_u16) count += 1;
            }
            if (count > 0 and self.cat_count < MAX_CATS) {
                self.cat_ids[self.cat_count] = cid;
                self.cat_counts[self.cat_count] = count;
                self.cat_count += 1;
            }
        }

        self.refreshPrecomputedScores();
    }

    fn refreshPrecomputedScores(self: *ZACore) void {
        const n = self.app_count;
        if (n == 0) {
            self.suggested_cache_count = 0;
            self.suggested_dirty = false;
            return;
        }
        const now_sec: i64 = time(null);
        for (0..n) |i| {
            const ce = &self.cold[i];
            const he = &self.hot[i];
            const f_sc = frecency.FrecencyStore.score(ce.launch_count, ce.last_launch_sec, now_sec);
            var bonus: i32 = @intFromFloat(@min(f_sc * 1.4, 95.0));
            if ((he.flags & FLAG_RUNNING) != 0) bonus += 18;
            he.frecency_bonus = @intCast(bonus);

            // Suggested score (running + frecency + everyday flagship tie-break)
            var sug_sc: f64 = f_sc;
            if ((he.flags & FLAG_RUNNING) != 0) sug_sc += 32.0;
            if (sug_sc <= 0.0) {
                const bid = self.coldStrSlice(ce.bundle_id_off, ce.bundle_id_len);
                if (std.mem.eql(u8, bid, "com.apple.Safari")) sug_sc = 8.0 else if (std.mem.eql(u8, bid, "com.apple.systempreferences")) sug_sc = 7.0 else if (std.mem.eql(u8, bid, "com.apple.Terminal")) sug_sc = 6.0 else if (std.mem.eql(u8, bid, "com.apple.Notes")) sug_sc = 5.0 else if (std.mem.eql(u8, bid, "com.apple.Music")) sug_sc = 4.0 else if (std.mem.eql(u8, bid, "com.apple.AppStore")) sug_sc = 3.0 else if (std.mem.eql(u8, bid, "com.apple.Photos")) sug_sc = 2.0 else sug_sc = 0.5;
            }
            self.scored_scratch[i] = .{
                .idx = @intCast(i),
                .score = @intFromFloat(@min(sug_sc * 100.0, 2_000_000_000.0)),
            };
        }

        // Partial selection of top 7 suggested apps (O(7*N) instead of O(N log N)!)
        const take = @min(n, MAX_SUGGESTED);
        for (0..take) |k| {
            var best_j = k;
            for (k + 1..n) |j| {
                const a = self.scored_scratch[j];
                const b = self.scored_scratch[best_j];
                if (a.score > b.score or (a.score == b.score and a.idx < b.idx)) {
                    best_j = j;
                }
            }
            if (best_j != k) {
                const tmp = self.scored_scratch[k];
                self.scored_scratch[k] = self.scored_scratch[best_j];
                self.scored_scratch[best_j] = tmp;
            }
            self.suggested_cache[k] = self.scored_scratch[k].idx;
        }
        self.suggested_cache_count = @intCast(take);
        self.suggested_dirty = false;
    }

    pub fn recordLaunch(self: *ZACore, app_index: u32, unix_sec: i64) void {
        if (app_index >= self.app_count) return;
        const ce = &self.cold[app_index];
        const rec = self.store.recordLaunch(ce.bundle_hash, unix_sec);
        ce.launch_count = rec.launch_count;
        ce.last_launch_sec = rec.last_launch_sec;
        self.store.save();
        self.suggested_dirty = true;
    }

    pub fn query(
        self: *ZACore,
        raw_query: []const u8,
        selected_cat_raw: u32,
        show_suggestions: bool,
    ) ZAQueryResult {
        const trimmed = std.mem.trim(u8, raw_query, " \t\r\n");
        self.completion_buf[0] = 0;
        self.action_buf[0] = 0;

        // 1. O(1) Fast Browse Mode (precomputed identity + suggested arrays, ZERO sorting!)
        if (trimmed.len == 0) {
            if (self.suggested_dirty) self.refreshPrecomputedScores();
            if (selected_cat_raw == 0) {
                return .{
                    .is_search_mode = false,
                    .app_store_fallback = false,
                    .suggested_count = if (show_suggestions) self.suggested_cache_count else 0,
                    .suggested_indices = &self.suggested_cache,
                    .item_count = @intCast(self.app_count),
                    .item_indices = &self.all_identity,
                    .top_match_index = std.math.maxInt(u32),
                    .inline_completion = @ptrCast(&self.completion_buf),
                    .completion_action = @ptrCast(&self.action_buf),
                };
            }
            const want_cat: u16 = @intCast(selected_cat_raw);
            var out_n: usize = 0;
            for (0..self.app_count) |i| {
                if (self.hot[i].category_u16 == want_cat) {
                    self.items_out[out_n] = @intCast(i);
                    out_n += 1;
                }
            }
            return .{
                .is_search_mode = false,
                .app_store_fallback = false,
                .suggested_count = 0,
                .suggested_indices = &self.suggested_cache,
                .item_count = @intCast(out_n),
                .item_indices = &self.items_out,
                .top_match_index = std.math.maxInt(u32),
                .inline_completion = @ptrCast(&self.completion_buf),
                .completion_action = @ptrCast(&self.action_buf),
            };
        }

        // 2. Supersonic Live Search Mode (L1-resident SoA + 64-bit bloom prefilter, ZERO allocs, ZERO syscalls!)
        if (self.suggested_dirty) self.refreshPrecomputedScores();

        var q_fold_buf: [192]u8 = undefined;
        const q_len = unicode_fold.foldUtf8(trimmed, &q_fold_buf);
        const q = q_fold_buf[0..q_len];
        const eff_q = if (q.len > 4 and std.mem.endsWith(u8, q, ".app")) q[0 .. q.len - 4] else q;
        const q_mask = computeCharMask(eff_q);
        const q_mask32 = foldMask32(q_mask);
        const allow_bundle = (eff_q.len >= 3);
        const want_cat: u16 = @intCast(selected_cat_raw);

        var hit_n: usize = 0;
        const n = self.app_count;
        for (0..n) |i| {
            const he = &self.hot[i];
            const name_pass = (he.name_mask & q_mask) == q_mask;
            const bundle_pass = allow_bundle and ((he.bundle_mask & q_mask32) == q_mask32);
            // Single-cycle bloom reject: skips ~95% of non-matching apps (zero com.apple.* pollution!)
            if (!name_pass and !bundle_pass) continue;
            if (want_cat != 0 and he.category_u16 != want_cat) continue;

            var best: i32 = 0;
            if (name_pass) {
                best = scoreString(
                    self.foldedSlice(he.disp_off, he.disp_len),
                    self.acrSlice(he.acr_disp_off, he.acr_disp_len),
                    eff_q,
                );
                // Skip duplicate English scoring when display == english (~75% of installed apps!)
                if ((he.flags & FLAG_SAME_ENG_DISP) == 0) {
                    const s_eng = scoreString(
                        self.foldedSlice(he.eng_off, he.eng_len),
                        self.acrSlice(he.acr_eng_off, he.acr_eng_len),
                        eff_q,
                    );
                    if (s_eng > 12 and (s_eng - 12) > best) best = s_eng - 12;
                }
            }

            if (best == 0 and bundle_pass) {
                const fb = self.foldedSlice(he.bundle_off, he.bundle_len);
                if (std.mem.indexOf(u8, fb, eff_q) != null) best = 180;
            }

            if (best > 0) {
                self.scored_scratch[hit_n] = .{
                    .idx = @intCast(i),
                    .score = best + @as(i32, he.frecency_bonus),
                };
                hit_n += 1;
            }
        }

        if (hit_n == 0) {
            const action = if (self.prefer_vi) "Tìm kiếm trong App Store" else "Search App Store";
            _ = copyZ(&self.action_buf, action);
            const full = if (self.prefer_vi) " — Tìm kiếm trong App Store" else " — Search App Store";
            _ = copyZ(&self.completion_buf, full);
            return .{
                .is_search_mode = true,
                .app_store_fallback = true,
                .suggested_count = 0,
                .suggested_indices = &self.suggested_cache,
                .item_count = 0,
                .item_indices = &self.items_out,
                .top_match_index = std.math.maxInt(u32),
                .inline_completion = @ptrCast(&self.completion_buf),
                .completion_action = @ptrCast(&self.action_buf),
            };
        }

        // Fast insertion sort for small hit sets (typical 1..15 hits), std.mem.sort for larger sets
        if (hit_n <= 24) {
            var i: usize = 1;
            while (i < hit_n) : (i += 1) {
                const key = self.scored_scratch[i];
                var j = i;
                while (j > 0) {
                    const prev = self.scored_scratch[j - 1];
                    if (prev.score > key.score or (prev.score == key.score and prev.idx < key.idx)) break;
                    self.scored_scratch[j] = prev;
                    j -= 1;
                }
                self.scored_scratch[j] = key;
            }
        } else {
            std.mem.sort(ScoredIdx, self.scored_scratch[0..hit_n], {}, struct {
                fn lessThan(_: void, a: ScoredIdx, b: ScoredIdx) bool {
                    if (a.score != b.score) return a.score > b.score;
                    return a.idx < b.idx;
                }
            }.lessThan);
        }

        for (0..hit_n) |i| {
            self.items_out[i] = self.scored_scratch[i].idx;
        }

        const top_idx = self.items_out[0];
        const open_word = if (self.prefer_vi) "Mở" else "Open";
        _ = copyZ(&self.action_buf, open_word);
        self.buildInlineCompletion(trimmed, q, top_idx, open_word);

        return .{
            .is_search_mode = true,
            .app_store_fallback = false,
            .suggested_count = 0,
            .suggested_indices = &self.suggested_cache,
            .item_count = @intCast(hit_n),
            .item_indices = &self.items_out,
            .top_match_index = top_idx,
            .inline_completion = @ptrCast(&self.completion_buf),
            .completion_action = @ptrCast(&self.action_buf),
        };
    }

    fn buildInlineCompletion(self: *ZACore, raw_q: []const u8, folded_q: []const u8, app_idx: u32, open_word: []const u8) void {
        var w: usize = 0;
        const max_w = self.completion_buf.len - 1;
        const he = &self.hot[app_idx];
        const ce = &self.cold[app_idx];

        const disp = self.coldStrSlice(ce.display_off, ce.display_len);
        const fd = self.foldedSlice(he.disp_off, he.disp_len);
        const fe = self.foldedSlice(he.eng_off, he.eng_len);

        var target_name = disp;
        if (!std.mem.startsWith(u8, fd, folded_q) and std.mem.startsWith(u8, fe, folded_q)) {
            target_name = self.coldStrSlice(ce.english_off, ce.english_len);
        }

        var full_app_name: [210]u8 = undefined;
        var full_len: usize = 0;
        const copy_n = @min(target_name.len, full_app_name.len - 5);
        @memcpy(full_app_name[0..copy_n], target_name[0..copy_n]);
        full_len = copy_n;
        if (!std.mem.endsWith(u8, target_name, ".app")) {
            @memcpy(full_app_name[full_len .. full_len + 4], ".app");
            full_len += 4;
        }

        var full_folded: [210]u8 = undefined;
        const ff_len = unicode_fold.foldUtf8(full_app_name[0..full_len], &full_folded);

        if (folded_q.len > 0 and std.mem.startsWith(u8, full_folded[0..ff_len], folded_q)) {
            const byte_off = utf8PrefixByteOffset(full_app_name[0..full_len], raw_q);
            const suffix = full_app_name[byte_off..full_len];
            const lower_hint = (raw_q.len > 0 and raw_q[0] >= 'a' and raw_q[0] <= 'z');
            for (suffix) |ch| {
                if (w >= max_w) break;
                self.completion_buf[w] = if (lower_hint and ch >= 'A' and ch <= 'Z') ch + 32 else ch;
                w += 1;
            }
            w = appendSlice(&self.completion_buf, w, " — ");
            w = appendSlice(&self.completion_buf, w, open_word);
        } else {
            w = appendSlice(&self.completion_buf, w, " — ");
            w = appendSlice(&self.completion_buf, w, disp);
        }
        self.completion_buf[w] = 0;
    }
};

fn copyZ(buf: []u8, src: []const u8) usize {
    const cap = buf.len - 1;
    const n = @min(src.len, cap);
    if (n > 0) @memcpy(buf[0..n], src[0..n]);
    buf[n] = 0;
    return n;
}

fn appendSlice(buf: []u8, pos: usize, s: []const u8) usize {
    const cap = buf.len - 1;
    if (pos >= cap) return cap;
    const n = @min(s.len, cap - pos);
    @memcpy(buf[pos .. pos + n], s[0..n]);
    return pos + n;
}

fn utf8PrefixByteOffset(full: []const u8, typed: []const u8) usize {
    var q_cps: usize = 0;
    var i: usize = 0;
    while (i < typed.len) {
        const len = std.unicode.utf8ByteSequenceLength(typed[i]) catch {
            i += 1;
            continue;
        };
        if (i + len > typed.len) break;
        const cp = std.unicode.utf8Decode(typed[i .. i + len]) catch {
            i += 1;
            continue;
        };
        i += len;
        if (cp >= 0x0300 and cp <= 0x036F) continue;
        q_cps += 1;
    }

    var f_cps: usize = 0;
    var j: usize = 0;
    while (j < full.len and f_cps < q_cps) {
        const len = std.unicode.utf8ByteSequenceLength(full[j]) catch {
            j += 1;
            continue;
        };
        if (j + len > full.len) break;
        const cp = std.unicode.utf8Decode(full[j .. j + len]) catch {
            j += 1;
            continue;
        };
        j += len;
        if (cp >= 0x0300 and cp <= 0x036F) continue;
        f_cps += 1;
    }
    return j;
}

fn basenameWithoutApp(path: []const u8) []const u8 {
    var base = path;
    if (std.mem.lastIndexOfScalar(u8, path, '/')) |idx| {
        base = path[idx + 1 ..];
    }
    if (std.mem.endsWith(u8, base, ".app")) {
        return base[0 .. base.len - 4];
    }
    return base;
}

inline fn scoreString(hay: []const u8, acronym: []const u8, eff_q: []const u8) i32 {
    if (hay.len == 0 or eff_q.len == 0) return 0;

    // Tier 1 & 2: Exact or prefix match (fastest check: compare first byte before slice check!)
    if (hay[0] == eff_q[0] and hay.len >= eff_q.len and std.mem.eql(u8, hay[0..eff_q.len], eff_q)) {
        if (hay.len == eff_q.len) return 1200;
        const tightness: i32 = @intCast(@min(@as(usize, 180), (eff_q.len * 180) / hay.len));
        return 920 + tightness;
    }

    // Tier 3: Word-boundary prefix match (or mid-word substring for >= 3 chars)
    if (std.mem.indexOf(u8, hay, eff_q)) |pos| {
        const at_word_start = (pos == 0) or (hay[pos - 1] == ' ' or hay[pos - 1] == '-' or hay[pos - 1] == '_' or hay[pos - 1] == '.');
        if (at_word_start) {
            return 720 - @as(i32, @intCast(@min(pos * 4, 100)));
        }
        if (eff_q.len >= 3) {
            return 460 - @as(i32, @intCast(@min(pos * 3, 120)));
        }
    }

    // Tier 4: Acronym prefix match (e.g. "cdht" -> "Cài đặt hệ thống", "alc" -> "Adobe Lightroom Classic")
    if (eff_q.len >= 2 and acronym.len >= eff_q.len and acronym[0] == eff_q[0] and std.mem.eql(u8, acronym[0..eff_q.len], eff_q)) {
        return 620 + @as(i32, @intCast(@min(eff_q.len * 15, 90)));
    }

    // Tier 5: Tight ordered fuzzy subsequence match (queries >= 3 chars)
    if (eff_q.len >= 3) {
        var qi: usize = 0;
        var prev_match: usize = 0;
        var consecutive: i32 = 0;
        var word_hits: i32 = 0;
        var first_match: usize = 0;
        for (hay, 0..) |ch, hi| {
            if (ch == eff_q[qi]) {
                if (qi == 0) first_match = hi;
                if (qi > 0 and hi == prev_match + 1) consecutive += 1;
                if (hi == 0 or hay[hi - 1] == ' ' or hay[hi - 1] == '-' or hay[hi - 1] == '_') word_hits += 1;
                prev_match = hi;
                qi += 1;
                if (qi == eff_q.len) {
                    const span_u: usize = hi - first_match + 1;
                    if (span_u > eff_q.len * 3 and word_hits < 2) return 0;
                    const span: i32 = @intCast(span_u);
                    const density = @divTrunc(@as(i32, @intCast(eff_q.len)) * 120, @max(span, 1));
                    return @max(80, 160 + consecutive * 28 + word_hits * 36 + density - @as(i32, @intCast(@min(first_match * 3, 60))));
                }
            }
        }
    }
    return 0;
}

// Fast POSIX directory scan directly in Zig
pub const ZADiscoverCallback = *const fn (ctx: ?*anyopaque, app_path: [*:0]const u8) callconv(.c) void;

fn scanDirRecursive(dir_path: [*:0]const u8, depth: u8, cb: ZADiscoverCallback, ctx: ?*anyopaque, total: *u32) void {
    const dp = c.opendir(dir_path) orelse return;
    defer _ = c.closedir(dp);

    const dir_slice = std.mem.span(dir_path);
    var child_buf: [768]u8 = undefined;
    @memcpy(child_buf[0..dir_slice.len], dir_slice);
    child_buf[dir_slice.len] = '/';

    while (c.readdir(dp)) |ent| {
        const name_ptr: [*:0]const u8 = @ptrCast(&ent.name);
        const name = std.mem.span(name_ptr);
        if (name.len == 0 or name[0] == '.') continue;
        if (dir_slice.len + 1 + name.len + 1 >= child_buf.len) continue;

        @memcpy(child_buf[dir_slice.len + 1 .. dir_slice.len + 1 + name.len], name);
        child_buf[dir_slice.len + 1 + name.len] = 0;

        if (name.len > 4 and std.mem.eql(u8, name[name.len - 4 ..], ".app")) {
            cb(ctx, @ptrCast(&child_buf));
            total.* += 1;
        } else if (depth > 0 and ent.type == c.DT.DIR) {
            if (std.mem.indexOfScalar(u8, name, '.') != null) continue;
            scanDirRecursive(@ptrCast(&child_buf), depth - 1, cb, ctx, total);
        }
    }
}

// ==================== C ABI EXPORTS ====================

export fn za_core_create(frecency_path: ?[*:0]const u8, prefer_vietnamese: bool) ?*ZACore {
    const core = std.heap.c_allocator.create(ZACore) catch return null;
    @memset(std.mem.asBytes(core), 0);
    core.prefer_vi = prefer_vietnamese;
    core.suggested_dirty = true;
    core.cold_str_used = 1;
    core.store = frecency.FrecencyStore.init(ZACore.cstrSlice(frecency_path));
    core.pinch_recognizer = .{};
    return core;
}

export fn za_core_destroy(core_opt: ?*ZACore) void {
    const core = core_opt orelse return;
    core.store.save();
    std.heap.c_allocator.destroy(core);
}

export fn za_core_set_locale_vietnamese(core_opt: ?*ZACore, prefer_vietnamese: bool) void {
    const core = core_opt orelse return;
    core.prefer_vi = prefer_vietnamese;
}

export fn za_scan_application_directories(
    home_dir: ?[*:0]const u8,
    include_utilities: bool,
    cb: ZADiscoverCallback,
    ctx: ?*anyopaque,
) u32 {
    var total: u32 = 0;
    const roots = [_]struct { path: [*:0]const u8, depth: u8 }{
        .{ .path = "/Applications", .depth = 1 },
        .{ .path = "/System/Applications", .depth = if (include_utilities) 1 else 0 },
    };
    for (roots) |r| {
        scanDirRecursive(r.path, r.depth, cb, ctx, &total);
    }

    if (home_dir) |hp| {
        const hs = std.mem.span(hp);
        var user_apps: [512]u8 = undefined;
        const suffix = "/Applications";
        if (hs.len + suffix.len + 1 < user_apps.len) {
            @memcpy(user_apps[0..hs.len], hs);
            @memcpy(user_apps[hs.len .. hs.len + suffix.len], suffix);
            user_apps[hs.len + suffix.len] = 0;
            scanDirRecursive(@ptrCast(&user_apps), 1, cb, ctx, &total);
        }
    }
    return total;
}

export fn za_core_begin_rebuild(core_opt: ?*ZACore) void {
    const core = core_opt orelse return;
    core.beginRebuild();
}

export fn za_core_add_app(
    core_opt: ?*ZACore,
    path: ?[*:0]const u8,
    bundle_id: ?[*:0]const u8,
    display_name: ?[*:0]const u8,
    english_name: ?[*:0]const u8,
    ls_category_uti: ?[*:0]const u8,
    is_running: bool,
) bool {
    const core = core_opt orelse return false;
    return core.addApp(
        ZACore.cstrSlice(path),
        ZACore.cstrSlice(bundle_id),
        ZACore.cstrSlice(display_name),
        ZACore.cstrSlice(english_name),
        ZACore.cstrSlice(ls_category_uti),
        is_running,
    );
}

export fn za_core_finish_rebuild(core_opt: ?*ZACore) void {
    const core = core_opt orelse return;
    core.finishRebuild();
}

export fn za_core_clear_running(core_opt: ?*ZACore) void {
    const core = core_opt orelse return;
    for (0..core.app_count) |i| {
        core.hot[i].flags &= ~FLAG_RUNNING;
    }
    core.suggested_dirty = true;
}

export fn za_core_mark_running_bundle(core_opt: ?*ZACore, bundle_id: ?[*:0]const u8) void {
    const core = core_opt orelse return;
    const bid = ZACore.cstrSlice(bundle_id);
    if (bid.len == 0) return;
    const h = unicode_fold.fnv1a64(bid);
    for (0..core.app_count) |i| {
        if (core.cold[i].bundle_hash == h) {
            core.hot[i].flags |= FLAG_RUNNING;
            core.suggested_dirty = true;
            return;
        }
    }
}

export fn za_core_record_launch(core_opt: ?*ZACore, app_index: u32, unix_sec: i64) void {
    const core = core_opt orelse return;
    core.recordLaunch(app_index, unix_sec);
}

export fn za_core_save_frecency(core_opt: ?*ZACore) void {
    const core = core_opt orelse return;
    core.store.save();
}

export fn za_core_app_count(core_opt: ?*const ZACore) u32 {
    const core = core_opt orelse return 0;
    return @intCast(core.app_count);
}

export fn za_core_get_app(core_opt: ?*const ZACore, app_index: u32, out_view: ?*ZAAppRecordView) bool {
    const core = core_opt orelse return false;
    const out = out_view orelse return false;
    if (app_index >= core.app_count) return false;
    const he = &core.hot[app_index];
    const ce = &core.cold[app_index];
    out.* = .{
        .app_id = app_index,
        .category_id = ce.category_u16,
        .path = core.coldStrPtr(ce.path_off),
        .bundle_id = core.coldStrPtr(ce.bundle_id_off),
        .display_name = core.coldStrPtr(ce.display_off),
        .english_name = core.coldStrPtr(ce.english_off),
        .launch_count = ce.launch_count,
        .last_launch_sec = ce.last_launch_sec,
        .is_running = (he.flags & FLAG_RUNNING) != 0,
    };
    return true;
}

export fn za_core_category_count(core_opt: ?*const ZACore) u32 {
    const core = core_opt orelse return 0;
    return @intCast(core.cat_count);
}

export fn za_core_get_category(core_opt: ?*const ZACore, cat_slot: u32, out_view: ?*ZACategoryPillView) bool {
    const core = core_opt orelse return false;
    const out = out_view orelse return false;
    if (cat_slot >= core.cat_count) return false;
    const cid = core.cat_ids[cat_slot];
    out.* = .{
        .category_id = @intFromEnum(cid),
        .title = cid.localizedNameZ(core.prefer_vi),
        .app_count = core.cat_counts[cat_slot],
    };
    return true;
}

export fn za_category_localized_name(category_id: u32, prefer_vietnamese: bool) [*:0]const u8 {
    return CategoryID.fromU32(category_id).localizedNameZ(prefer_vietnamese);
}

export fn za_category_from_ls_uti(ls_category_uti: ?[*:0]const u8, bundle_id: ?[*:0]const u8) u32 {
    return @intFromEnum(categories.mapFromLSCategoryAndBundle(
        ZACore.cstrSlice(ls_category_uti),
        ZACore.cstrSlice(bundle_id),
    ));
}

export fn za_core_query(
    core_opt: ?*ZACore,
    query_utf8: ?[*:0]const u8,
    selected_category_id: u32,
    show_suggestions: bool,
) ZAQueryResult {
    const core = core_opt orelse {
        const empty_u32: [1]u32 = .{0};
        return .{
            .is_search_mode = false,
            .app_store_fallback = false,
            .suggested_count = 0,
            .suggested_indices = &empty_u32,
            .item_count = 0,
            .item_indices = &empty_u32,
            .top_match_index = std.math.maxInt(u32),
            .inline_completion = "",
            .completion_action = "",
        };
    };
    return core.query(ZACore.cstrSlice(query_utf8), selected_category_id, show_suggestions);
}

export fn za_motion_advance(state: *spring.SpringState, target: f64, channel: spring.Channel, dt: f64, reduced: bool) bool {
    return spring.advance(state, target, channel, dt, reduced);
}

export fn za_spring_step(
    state: ?*spring.SpringState,
    target: f64,
    stiffness: f64,
    damping: f64,
    dt_sec: f64,
    clamp_overshoot: bool,
) bool {
    const s = state orelse return true;
    return spring.step(s, target, stiffness, damping, dt_sec, clamp_overshoot);
}

export fn za_gesture_reset(core_opt: ?*ZACore) void {
    const core = core_opt orelse return;
    // New device session. Unlike a finger lift, this must discard the old
    // timestamp and cooldown even if the new device's clock starts earlier.
    core.pinch_recognizer = .{};
}

export fn za_gesture_feed_frame(
    core_opt: ?*ZACore,
    touches_opt: ?[*]const gesture.ZATouchPoint,
    touch_count: u32,
    timestamp_sec: f64,
    aspect_ratio: f64,
    panel_is_open: bool,
) gesture.ZAGestureOutput {
    const core = core_opt orelse return .{
        .phase = @intFromEnum(gesture.ZAGesturePhase.idle),
        .is_opening = false,
        .progress = 0.0,
        .velocity = 0.0,
    };
    const count: usize = @min(@as(usize, touch_count), 32);
    const slice: []const gesture.ZATouchPoint = if (touches_opt) |ptr| ptr[0..count] else &.{};
    return core.pinch_recognizer.feedFrame(slice, timestamp_sec, aspect_ratio, panel_is_open);
}

// ==================== ZIG UNIT TESTS ====================

test {
    _ = categories;
    _ = unicode_fold;
    _ = frecency;
    _ = spring;
    _ = gesture;
}

test "SoA core size, search ranking, vietnamese folding, inline completion, and App Store fallback" {
    try std.testing.expect(@sizeOf(ZACore) < 220 * 1024);

    const core = za_core_create(null, true).?;
    defer za_core_destroy(core);

    core.beginRebuild();
    _ = core.addApp("/Applications/Cove.app", "com.william.cove", "Cove", "Cove", "public.app-category.utilities", true);
    _ = core.addApp("/System/Applications/System Settings.app", "com.apple.systempreferences", "Cài đặt hệ thống", "System Settings", "public.app-category.utilities", false);
    _ = core.addApp("/Applications/Safari.app", "com.apple.Safari", "Safari", "Safari", "", true);
    _ = core.addApp("/Applications/Adobe Lightroom Classic.app", "com.adobe.LightroomClassicCC7", "Adobe Lightroom Classic", "Adobe Lightroom Classic", "public.app-category.photography", false);
    core.finishRebuild();

    try std.testing.expectEqual(@as(usize, 4), core.app_count);
    try std.testing.expect(core.cat_count >= 3);

    const browse = core.query("", 0, true);
    try std.testing.expect(!browse.is_search_mode);
    try std.testing.expectEqual(@as(u32, 4), browse.suggested_count);
    try std.testing.expectEqual(@as(u32, 4), browse.item_count);

    const r_co = core.query("co", 0, true);
    try std.testing.expect(r_co.is_search_mode);
    try std.testing.expect(!r_co.app_store_fallback);
    try std.testing.expectEqual(@as(u32, 1), r_co.item_count);
    try std.testing.expectEqualStrings("ve.app — Mở", std.mem.span(r_co.inline_completion));

    // Also verify ".app" query still passes bloom bitmask!
    const r_cove_app = core.query("cove.app", 0, true);
    try std.testing.expectEqual(@as(u32, 1), r_cove_app.item_count);

    const r_vi = core.query("cai dat", 0, true);
    try std.testing.expectEqual(@as(u32, 1), r_vi.item_count);
    var v: ZAAppRecordView = undefined;
    try std.testing.expect(za_core_get_app(core, r_vi.top_match_index, &v));
    try std.testing.expectEqualStrings("Cài đặt hệ thống", std.mem.span(v.display_name));

    const r_acr = core.query("alc", 0, true);
    try std.testing.expectEqual(@as(u32, 1), r_acr.item_count);
    try std.testing.expect(za_core_get_app(core, r_acr.top_match_index, &v));
    try std.testing.expectEqualStrings("Adobe Lightroom Classic", std.mem.span(v.display_name));

    const r_none = core.query("qi", 0, true);
    try std.testing.expect(r_none.is_search_mode);
    try std.testing.expect(r_none.app_store_fallback);
    try std.testing.expectEqual(@as(u32, 0), r_none.item_count);
}
