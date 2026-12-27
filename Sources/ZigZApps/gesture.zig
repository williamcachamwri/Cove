const std = @import("std");

pub const ZATouchPoint = extern struct {
    x: f32,
    y: f32,
    state: i32,
    size: f32,
};

pub const ZAGesturePhase = enum(u32) {
    idle = 0,
    began = 1,
    changed = 2,
    committed = 3,
    cancelled = 4,
};

pub const ZAGestureOutput = extern struct {
    phase: u32,
    is_opening: bool,
    progress: f64,
    velocity: f64,
};

/// Zero-allocation 120Hz 4/5-finger trackpad pinch & spread recognizer (1:1 macOS Launchpad/Apps).
/// Uses BOTH mean centroid radius AND max pairwise hand span (D_max) so even asymmetric
/// thumb-anchored pinches/spreads (1 thumb stationary + 3/4 fingers converging or spreading out)
/// trigger effortlessly while 4-finger Space / Mission Control parallel swipes are 100% rejected.
pub const PinchGestureRecognizer = struct {
    armed_frames: u8 = 0,
    engaged: bool = false,
    rejected: bool = false,
    is_opening: bool = true,
    base_radius: f64 = 0.0,
    base_span: f64 = 0.0,
    base_cx: f64 = 0.0,
    base_cy: f64 = 0.0,
    progress: f64 = 0.0,
    velocity: f64 = 0.0,
    last_timestamp: f64 = 0.0,
    cooldown_until: f64 = 0.0,

    pub fn reset(self: *PinchGestureRecognizer) void {
        self.armed_frames = 0;
        self.engaged = false;
        self.rejected = false;
        self.base_radius = 0.0;
        self.base_span = 0.0;
        self.progress = 0.0;
        self.velocity = 0.0;
    }

    pub fn feedFrame(
        self: *PinchGestureRecognizer,
        touches: []const ZATouchPoint,
        timestamp_sec: f64,
        aspect_ratio: f64,
        panel_is_open: bool,
    ) ZAGestureOutput {
        const aspect = if (aspect_ratio > 0.5 and aspect_ratio < 3.0) aspect_ratio else 1.45;

        // Collect valid active fingertip contacts (MTTouchState 2..5 touching glass, non-palm)
        var xs: [16]f64 = undefined;
        var ys: [16]f64 = undefined;
        var n: usize = 0;
        for (touches) |t| {
            if (n >= 16) break;
            if (t.state >= 2 and t.state <= 5 and t.size > 0.0 and t.size < 5.0) {
                xs[n] = @as(f64, t.x) * aspect;
                ys[n] = @as(f64, t.y);
                n += 1;
            }
        }

        // All fingers lifted
        if (n == 0) {
            if (self.engaged) {
                const out = self.finalizeOnRelease(timestamp_sec);
                self.reset();
                return out;
            }
            self.reset();
            return idleOutput();
        }

        // Post-commit cooldown prevents lingering lift fingers from re-triggering
        if (timestamp_sec < self.cooldown_until) {
            return idleOutput();
        }

        // If user already engaged a pinch/spread and drops below 3 fingers -> release handoff!
        if (self.engaged and n < 3) {
            const out = self.finalizeOnRelease(timestamp_sec);
            self.reset();
            return out;
        }

        // Wait for at least 4 fingers to arm (4 or 5 fingers)
        if (!self.engaged and n < 4) {
            self.armed_frames = 0;
            return idleOutput();
        }

        if (self.rejected) {
            return idleOutput();
        }

        // Compute centroid, mean Euclidean radius, and max pairwise hand span (D_max)
        var sum_x: f64 = 0.0;
        var sum_y: f64 = 0.0;
        for (0..n) |i| {
            sum_x += xs[i];
            sum_y += ys[i];
        }
        const nf: f64 = @floatFromInt(n);
        const cx = sum_x / nf;
        const cy = sum_y / nf;

        var sum_r: f64 = 0.0;
        for (0..n) |i| {
            const dx = xs[i] - cx;
            const dy = ys[i] - cy;
            sum_r += @sqrt(dx * dx + dy * dy);
        }
        const radius = sum_r / nf;

        var max_d2: f64 = 0.0;
        for (0..n) |i| {
            var j = i + 1;
            while (j < n) : (j += 1) {
                const dx = xs[i] - xs[j];
                const dy = ys[i] - ys[j];
                const d2 = dx * dx + dy * dy;
                if (d2 > max_d2) max_d2 = d2;
            }
        }
        const span = @sqrt(max_d2);

        // Arming phase: 2 steady frames of >=4 fingers so sequential landings settle
        if (!self.engaged) {
            if (self.armed_frames == 0) {
                self.armed_frames = 1;
                self.base_radius = radius;
                self.base_span = span;
                self.base_cx = cx;
                self.base_cy = cy;
                self.is_opening = !panel_is_open;
                self.last_timestamp = timestamp_sec;
                return idleOutput();
            }
            if (self.armed_frames == 1) {
                self.armed_frames = 2;
                if (self.is_opening) {
                    // Pinch-in: anchor to widest initial spread
                    self.base_radius = @max(self.base_radius, radius);
                    self.base_span = @max(self.base_span, span);
                } else {
                    // Spread-out: anchor to tightest initial cluster!
                    self.base_radius = @min(self.base_radius, radius);
                    self.base_span = @min(self.base_span, span);
                }
                self.base_cx = (self.base_cx + cx) * 0.5;
                self.base_cy = (self.base_cy + cy) * 0.5;
                self.last_timestamp = timestamp_sec;
                return idleOutput();
            }

            const c_dx = cx - self.base_cx;
            const c_dy = cy - self.base_cy;
            const c_shift = @sqrt(c_dx * c_dx + c_dy * c_dy);

            if (self.is_opening) {
                // While fingers are still settling outward slightly before pinching in
                if (span > self.base_span and c_shift < 0.09) {
                    self.base_span = span;
                    self.base_radius = @max(self.base_radius, radius);
                }
                const shrink_span = self.base_span - span;
                const shrink_r = self.base_radius - radius;

                // Reject 4-finger parallel swipe (Spaces / Mission Control):
                // Centroid translates far while hand span barely changes!
                if (c_shift > 0.13 and c_shift > @abs(shrink_span) * 1.95) {
                    self.rejected = true;
                    return idleOutput();
                }

                // Engage pinch-in once hand span & radius converge radially
                if (self.base_span >= 0.18 and
                    shrink_span >= 0.042 and
                    (shrink_span / self.base_span) >= 0.10 and
                    shrink_r >= 0.016)
                {
                    self.engaged = true;
                    const p = computeOpenProgress(self.base_span, span);
                    self.progress = p;
                    self.velocity = 0.0;
                    self.last_timestamp = timestamp_sec;
                    return .{
                        .phase = @intFromEnum(ZAGesturePhase.began),
                        .is_opening = true,
                        .progress = p,
                        .velocity = 0.0,
                    };
                }
            } else {
                // Closing (Spread-out: "đang chụm thì toả 4-5 ngón ra"):
                // Track tightest starting cluster while fingers settle before spreading out
                if (span < self.base_span and c_shift < 0.09) {
                    self.base_span = span;
                    self.base_radius = @min(self.base_radius, radius);
                }
                const expand_span = span - self.base_span;
                const expand_r = radius - self.base_radius;

                // Reject 4-finger parallel swipe
                if (c_shift > 0.13 and c_shift > @abs(expand_span) * 1.95) {
                    self.rejected = true;
                    return idleOutput();
                }

                // Engage spread-out once clustered fingers expand radially
                const denom = @max(self.base_span, 0.22);
                if (expand_span >= 0.040 and
                    (expand_span / denom) >= 0.11 and
                    expand_r >= 0.015)
                {
                    self.engaged = true;
                    const p = computeCloseProgress(self.base_span, span);
                    self.progress = p;
                    self.velocity = 0.0;
                    self.last_timestamp = timestamp_sec;
                    return .{
                        .phase = @intFromEnum(ZAGesturePhase.began),
                        .is_opening = false,
                        .progress = p,
                        .velocity = 0.0,
                    };
                }
            }
            return idleOutput();
        }

        // Engaged 120Hz live follow under fingers!
        const next_p = if (self.is_opening)
            computeOpenProgress(self.base_span, span)
        else
            computeCloseProgress(self.base_span, span);

        const dt = timestamp_sec - self.last_timestamp;
        if (dt > 0.001 and dt < 0.2) {
            const inst_v = (next_p - self.progress) / dt;
            self.velocity = self.velocity * 0.55 + inst_v * 0.45;
        }
        self.progress = next_p;
        self.last_timestamp = timestamp_sec;

        return .{
            .phase = @intFromEnum(ZAGesturePhase.changed),
            .is_opening = self.is_opening,
            .progress = next_p,
            .velocity = self.velocity,
        };
    }

    fn finalizeOnRelease(self: *PinchGestureRecognizer, timestamp_sec: f64) ZAGestureOutput {
        const committed = if (self.is_opening)
            (self.progress >= 0.32 or (self.progress >= 0.14 and self.velocity >= 0.90))
        else
            (self.progress <= 0.68 or (self.progress <= 0.86 and self.velocity <= -0.90));

        if (committed) {
            self.cooldown_until = timestamp_sec + 0.22;
        }
        return .{
            .phase = @intFromEnum(if (committed) ZAGesturePhase.committed else ZAGesturePhase.cancelled),
            .is_opening = self.is_opening,
            .progress = self.progress,
            .velocity = self.velocity,
        };
    }
};

fn computeOpenProgress(base_span: f64, cur_span: f64) f64 {
    const travel = @max(base_span * 0.42, 0.14);
    const raw = (base_span - cur_span) / travel;
    return std.math.clamp(raw, 0.0, 1.0);
}

fn computeCloseProgress(base_span: f64, cur_span: f64) f64 {
    const travel = @max(base_span * 0.55, 0.16);
    const closed_frac = (cur_span - base_span) / travel;
    return std.math.clamp(1.0 - closed_frac, 0.0, 1.0);
}

fn idleOutput() ZAGestureOutput {
    return .{
        .phase = @intFromEnum(ZAGesturePhase.idle),
        .is_opening = false,
        .progress = 0.0,
        .velocity = 0.0,
    };
}

fn makeRing(cx: f32, cy: f32, r: f32, count: usize) [5]ZATouchPoint {
    var pts: [5]ZATouchPoint = undefined;
    for (0..count) |i| {
        const ang: f32 = (@as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(count))) * 6.2831853;
        pts[i] = .{
            .x = cx + @cos(ang) * r,
            .y = cy + @sin(ang) * r,
            .state = 4,
            .size = 1.2,
        };
    }
    return pts;
}

/// Simulates real MacBook hand posture: stationary thumb at bottom-left + 3 fingers moving radially!
fn makeThumbPlusThree(spread: f32) [4]ZATouchPoint {
    return .{
        .{ .x = 0.36, .y = 0.22, .state = 4, .size = 1.6 }, // Stationary thumb
        .{ .x = 0.40 + spread * 0.45, .y = 0.30 + spread * 0.85, .state = 4, .size = 1.1 },
        .{ .x = 0.46 + spread * 0.65, .y = 0.32 + spread * 0.90, .state = 4, .size = 1.1 },
        .{ .x = 0.52 + spread * 0.80, .y = 0.28 + spread * 0.78, .state = 4, .size = 1.0 },
    };
}

test "4-finger pinch-in interactively opens and commits" {
    var rec = PinchGestureRecognizer{};
    var t: f64 = 1.0;

    var f = makeRing(0.5, 0.5, 0.28, 4);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.idle), rec.feedFrame(f[0..4], t, 1.48, false).phase);
    t += 0.01;
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.idle), rec.feedFrame(f[0..4], t, 1.48, false).phase);

    t += 0.01;
    f = makeRing(0.5, 0.5, 0.22, 4);
    const b = rec.feedFrame(f[0..4], t, 1.48, false);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.began), b.phase);
    try std.testing.expect(b.is_opening);
    try std.testing.expect(b.progress > 0.1);

    t += 0.02;
    f = makeRing(0.5, 0.5, 0.14, 4);
    const ch = rec.feedFrame(f[0..4], t, 1.48, false);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.changed), ch.phase);
    try std.testing.expect(ch.progress > 0.7);

    t += 0.01;
    const end = rec.feedFrame(&.{}, t, 1.48, false);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.committed), end.phase);
    try std.testing.expect(end.is_opening);
}

test "stationary-thumb + 3-finger pinch-in AND spread-out both work 1:1" {
    var rec = PinchGestureRecognizer{};
    var t: f64 = 10.0;

    // 1) Pinch IN with stationary thumb -> opens!
    var f = makeThumbPlusThree(0.42);
    _ = rec.feedFrame(&f, t, 1.48, false);
    t += 0.01;
    _ = rec.feedFrame(&f, t, 1.48, false);
    t += 0.01;
    f = makeThumbPlusThree(0.28);
    const b1 = rec.feedFrame(&f, t, 1.48, false);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.began), b1.phase);
    try std.testing.expect(b1.is_opening);
    t += 0.02;
    f = makeThumbPlusThree(0.14);
    const ch1 = rec.feedFrame(&f, t, 1.48, false);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.changed), ch1.phase);
    try std.testing.expect(ch1.progress > 0.65);
    t += 0.01;
    const end1 = rec.feedFrame(&.{}, t, 1.48, false);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.committed), end1.phase);
    try std.testing.expect(end1.is_opening);

    // 2) Now panel is open: start clustered + spread 3 fingers OUT away from thumb -> closes!
    t += 0.35;
    f = makeThumbPlusThree(0.10);
    _ = rec.feedFrame(&f, t, 1.48, true);
    t += 0.01;
    _ = rec.feedFrame(&f, t, 1.48, true);
    t += 0.01;
    f = makeThumbPlusThree(0.22);
    const b2 = rec.feedFrame(&f, t, 1.48, true);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.began), b2.phase);
    try std.testing.expect(!b2.is_opening);
    t += 0.02;
    f = makeThumbPlusThree(0.38);
    const ch2 = rec.feedFrame(&f, t, 1.48, true);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.changed), ch2.phase);
    try std.testing.expect(ch2.progress < 0.35);
    t += 0.01;
    const end2 = rec.feedFrame(&.{}, t, 1.48, true);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.committed), end2.phase);
    try std.testing.expect(!end2.is_opening);
}

test "4-finger horizontal Space swipe is cleanly rejected" {
    var rec = PinchGestureRecognizer{};
    var t: f64 = 2.0;

    var f = makeRing(0.30, 0.50, 0.22, 4);
    _ = rec.feedFrame(f[0..4], t, 1.48, false);
    t += 0.01;
    _ = rec.feedFrame(f[0..4], t, 1.48, false);

    var step: usize = 1;
    while (step <= 10) : (step += 1) {
        t += 0.01;
        f = makeRing(0.30 + @as(f32, @floatFromInt(step)) * 0.03, 0.50, 0.215, 4);
        const out = rec.feedFrame(f[0..4], t, 1.48, false);
        try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.idle), out.phase);
    }
}

test "4-finger spread-out interactively closes when open" {
    var rec = PinchGestureRecognizer{};
    var t: f64 = 5.0;

    var f = makeRing(0.5, 0.5, 0.13, 5);
    _ = rec.feedFrame(&f, t, 1.48, true);
    t += 0.01;
    _ = rec.feedFrame(&f, t, 1.48, true);

    t += 0.01;
    f = makeRing(0.5, 0.5, 0.18, 5);
    const b = rec.feedFrame(&f, t, 1.48, true);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.began), b.phase);
    try std.testing.expect(!b.is_opening);

    t += 0.02;
    f = makeRing(0.5, 0.5, 0.25, 5);
    const ch = rec.feedFrame(&f, t, 1.48, true);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.changed), ch.phase);
    try std.testing.expect(ch.progress < 0.3);

    t += 0.01;
    const end = rec.feedFrame(&.{}, t, 1.48, true);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.committed), end.phase);
    try std.testing.expect(!end.is_opening);
}

test "aborted 4-finger pinch cancels smoothly" {
    var rec = PinchGestureRecognizer{};
    var t: f64 = 8.0;

    var f = makeRing(0.5, 0.5, 0.28, 4);
    _ = rec.feedFrame(f[0..4], t, 1.48, false);
    t += 0.01;
    _ = rec.feedFrame(f[0..4], t, 1.48, false);

    t += 0.02;
    f = makeRing(0.5, 0.5, 0.23, 4);
    _ = rec.feedFrame(f[0..4], t, 1.48, false);

    t += 0.04;
    f = makeRing(0.5, 0.5, 0.27, 4);
    _ = rec.feedFrame(f[0..4], t, 1.48, false);

    t += 0.02;
    const end = rec.feedFrame(&.{}, t, 1.48, false);
    try std.testing.expectEqual(@intFromEnum(ZAGesturePhase.cancelled), end.phase);
}
