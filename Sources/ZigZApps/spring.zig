const std = @import("std");

pub const SpringState = extern struct {
    pos: f64,
    vel: f64,
};

/// Ultra-fast sub-stepped frame-rate-independent spring integrator (identical settling across 60Hz, 120Hz ProMotion, and hitches).
pub fn step(
    state: *SpringState,
    target: f64,
    stiffness: f64,
    damping: f64,
    dt_raw: f64,
    clamp_overshoot: bool,
) bool {
    const dt = @max(0.0005, @min(dt_raw, 0.10));
    var pos = state.pos;
    var vel = state.vel;
    const prev_sign = target - pos;

    if (dt <= (1.0 / 120.0) + 1e-5) {
        // 99.9% hot path on 120Hz ProMotion: exact 2x sub-step with zero divisions
        const h = dt * 0.5;
        vel += (-stiffness * (pos - target) - damping * vel) * h;
        pos += vel * h;
        vel += (-stiffness * (pos - target) - damping * vel) * h;
        pos += vel * h;
    } else {
        const steps: usize = @max(@as(usize, 2), @as(usize, @intFromFloat(@ceil(dt * 240.0))));
        const h = dt / @as(f64, @floatFromInt(steps));
        for (0..steps) |_| {
            vel += (-stiffness * (pos - target) - damping * vel) * h;
            pos += vel * h;
        }
    }

    if (clamp_overshoot) {
        if ((prev_sign > 0.0 and pos > target) or (prev_sign < 0.0 and pos < target)) {
            pos = target;
            vel = 0.0;
        }
    }

    if (@abs(target - pos) < 0.0008 and @abs(vel) < 0.004) {
        state.pos = target;
        state.vel = 0.0;
        return true;
    }
    state.pos = pos;
    state.vel = vel;
    return false;
}

test "spring convergence parity 60Hz vs 120Hz" {
    var s60 = SpringState{ .pos = 0.0, .vel = 0.0 };
    var s120 = SpringState{ .pos = 0.0, .vel = 0.0 };
    for (0..30) |_| _ = step(&s60, 1.0, 340.0, 30.0, 1.0 / 60.0, false);
    for (0..60) |_| _ = step(&s120, 1.0, 340.0, 30.0, 1.0 / 120.0, false);
    try std.testing.expect(@abs(s60.pos - s120.pos) < 0.002);
    try std.testing.expect(s120.pos > 0.98);
}

// ZigZApps motion channels. Keep ordinals in sync with ZAMotionChannel.
pub const Channel = enum(u32) { reveal, dismiss, launch, content, filter, focus, highlight };

pub fn advance(state: *SpringState, target: f64, channel: Channel, dt: f64, reduced: bool) bool {
    if (reduced and channel != .reveal and channel != .dismiss and channel != .launch) {
        state.* = .{ .pos = target, .vel = 0 };
        return true;
    }
    // Unit mass. Stop at the first crossing so a selection never rebounds.
    const tuning: [2]f64 = switch (channel) {
        .reveal => .{ 880, 46 },
        .dismiss => .{ 1320, 54 },
        .launch => .{ 1840, 62 },
        .content => .{ 760, 43 },
        .filter => .{ 1040, 49 },
        .focus => .{ 1980, 68 },
        .highlight => .{ 1680, 60 },
    };
    if (state.pos == target or step(state, target, tuning[0], tuning[1], dt, true)) {
        state.* = .{ .pos = target, .vel = 0 };
        return true;
    }
    return false;
}

test "ZigZApps motion lands without bounce across refresh rates" {
    for ([_]usize{ 60, 90, 120, 144 }) |hz| {
        const dt = 1.0 / @as(f64, @floatFromInt(hz));
        inline for (std.meta.tags(Channel)) |channel| {
            const distance: f64 = if (channel == .focus) 115 else 1;
            var state = SpringState{ .pos = 0, .vel = 0 };
            for (0..hz / 4) |_| {
                const prev = state.pos;
                if (advance(&state, distance, channel, dt, false)) break;
                try std.testing.expect(state.pos >= prev and state.pos <= distance);
            }
            try std.testing.expect(state.pos == distance and state.vel == 0);
        }
    }
}

test "ZigZApps reversal after a hitch and reduced motion" {
    var state = SpringState{ .pos = 0.2, .vel = 7 };
    _ = advance(&state, 1, .reveal, 0.05, false);
    for (0..24) |_| _ = advance(&state, 0, .dismiss, 1.0 / 120.0, false);
    try std.testing.expect(state.pos == 0 and state.vel == 0);
    try std.testing.expect(advance(&state, 115, .focus, 1.0 / 120.0, true));
    try std.testing.expect(state.pos == 115 and state.vel == 0);
}
