const std = @import("std");
const c = std.c;

extern "c" fn unlink(path: [*:0]const u8) c_int;

const MAGIC: [4]u8 = .{ 'Z', 'A', 'F', '1' };
pub const MAX_RECORDS: usize = 512;

pub const FrecencyRecord = extern struct {
    bundle_hash: u64,
    launch_count: u32,
    _pad: u32 = 0,
    last_launch_sec: i64,
};

const FileHeader = extern struct {
    magic: [4]u8,
    count: u32,
};

pub const FrecencyStore = struct {
    records: [MAX_RECORDS]FrecencyRecord = undefined,
    count: usize = 0,
    path_buf: [512]u8 = undefined,
    path_len: usize = 0,
    dirty: bool = false,

    pub fn init(path: []const u8) FrecencyStore {
        var self = FrecencyStore{};
        if (path.len > 0 and path.len < self.path_buf.len) {
            @memcpy(self.path_buf[0..path.len], path);
            self.path_buf[path.len] = 0;
            self.path_len = path.len;
            self.load();
        }
        return self;
    }

    pub fn load(self: *FrecencyStore) void {
        if (self.path_len == 0) return;
        const fp = c.fopen(@ptrCast(&self.path_buf), "rb") orelse return;
        defer _ = c.fclose(fp);

        var hdr: FileHeader = undefined;
        if (c.fread(std.mem.asBytes(&hdr).ptr, @sizeOf(FileHeader), 1, fp) != 1) return;
        if (!std.mem.eql(u8, &hdr.magic, &MAGIC)) return;

        const to_read = @min(@as(usize, hdr.count), MAX_RECORDS);
        if (to_read == 0) return;
        const got = c.fread(std.mem.sliceAsBytes(self.records[0..to_read]).ptr, @sizeOf(FrecencyRecord), to_read, fp);
        self.count = got;
        self.dirty = false;
    }

    pub fn save(self: *FrecencyStore) void {
        if (self.path_len == 0 or !self.dirty) return;
        // Ensure parent directory exists
        if (std.mem.lastIndexOfScalar(u8, self.path_buf[0..self.path_len], '/')) |slash| {
            var dir_buf: [512]u8 = undefined;
            if (slash > 0 and slash < dir_buf.len) {
                @memcpy(dir_buf[0..slash], self.path_buf[0..slash]);
                dir_buf[slash] = 0;
                _ = c.mkdir(@ptrCast(&dir_buf), 0o755);
            }
        }
        const fp = c.fopen(@ptrCast(&self.path_buf), "wb") orelse return;
        defer _ = c.fclose(fp);

        const hdr = FileHeader{
            .magic = MAGIC,
            .count = @intCast(self.count),
        };
        _ = c.fwrite(std.mem.asBytes(&hdr).ptr, @sizeOf(FileHeader), 1, fp);
        if (self.count > 0) {
            _ = c.fwrite(std.mem.sliceAsBytes(self.records[0..self.count]).ptr, @sizeOf(FrecencyRecord), self.count, fp);
        }
        self.dirty = false;
    }

    pub fn lookup(self: *const FrecencyStore, hash: u64) ?FrecencyRecord {
        for (self.records[0..self.count]) |rec| {
            if (rec.bundle_hash == hash) return rec;
        }
        return null;
    }

    pub fn recordLaunch(self: *FrecencyStore, hash: u64, now_sec: i64) FrecencyRecord {
        for (self.records[0..self.count]) |*rec| {
            if (rec.bundle_hash == hash) {
                rec.launch_count +|= 1;
                rec.last_launch_sec = now_sec;
                self.dirty = true;
                return rec.*;
            }
        }
        const new_rec = FrecencyRecord{
            .bundle_hash = hash,
            .launch_count = 1,
            .last_launch_sec = now_sec,
        };
        if (self.count < MAX_RECORDS) {
            self.records[self.count] = new_rec;
            self.count += 1;
        } else {
            // Evict oldest entry
            var oldest_idx: usize = 0;
            for (self.records[1..MAX_RECORDS], 1..) |rec, idx| {
                if (rec.last_launch_sec < self.records[oldest_idx].last_launch_sec) {
                    oldest_idx = idx;
                }
            }
            self.records[oldest_idx] = new_rec;
        }
        self.dirty = true;
        return new_rec;
    }

    /// Computes recency-weighted frecency score (half-life ~7 days).
    pub fn score(launch_count: u32, last_launch_sec: i64, now_sec: i64) f64 {
        if (launch_count == 0) return 0.0;
        const age_sec: f64 = @floatFromInt(@max(@as(i64, 0), now_sec - last_launch_sec));
        const age_days = age_sec / 86400.0;
        const decay = @exp(-age_days * (0.69314718 / 7.0));
        return (@as(f64, @floatFromInt(launch_count)) * 12.0 + 25.0) * decay;
    }
};

test "frecency binary persistence and decay" {
    const tmp = "/tmp/zapps_frecency_unit_test.bin";
    var s1 = FrecencyStore.init(tmp);
    s1.count = 0;
    _ = s1.recordLaunch(0x1234, 1_700_000_000);
    _ = s1.recordLaunch(0x1234, 1_700_000_500);
    _ = s1.recordLaunch(0x5678, 1_700_000_100);
    s1.save();

    const s2 = FrecencyStore.init(tmp);
    try std.testing.expectEqual(@as(usize, 2), s2.count);
    const r = s2.lookup(0x1234).?;
    try std.testing.expectEqual(@as(u32, 2), r.launch_count);
    try std.testing.expect(FrecencyStore.score(2, 1_700_000_500, 1_700_000_600) > FrecencyStore.score(1, 1_699_000_000, 1_700_000_600));
    _ = unlink(tmp);
}
