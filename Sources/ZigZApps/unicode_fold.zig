const std = @import("std");

/// Ultra-fast zero-allocation UTF-8 case + Vietnamese/Latin diacritic folding.
/// Folds e.g. "Cài đặt hệ thống" -> "cai dat he thong", "Ảnh" -> "anh", "Đồng hồ" -> "dong ho",
/// while preserving CJK / non-Latin UTF-8 bytes intact so Chinese/Japanese/Korean app names match too!
pub fn foldUtf8(input: []const u8, out: []u8) usize {
    var r: usize = 0;
    var w: usize = 0;
    while (r < input.len and w < out.len) {
        const b0 = input[r];
        if (b0 < 0x80) {
            out[w] = if (b0 >= 'A' and b0 <= 'Z') b0 + 32 else b0;
            r += 1;
            w += 1;
            continue;
        }
        const seq_len = std.unicode.utf8ByteSequenceLength(b0) catch {
            r += 1;
            continue;
        };
        if (r + seq_len > input.len) break;
        const cp = std.unicode.utf8Decode(input[r .. r + seq_len]) catch {
            r += 1;
            continue;
        };
        r += seq_len;

        // Skip combining diacritical marks (NFD decomposed macOS filenames! macOS HFS+/APFS frequently
        // returns NFD decomposed UTF-8 like 'a' + U+0300, 'o' + U+031B + U+0302!)
        if (cp >= 0x0300 and cp <= 0x036F) continue;

        if (foldLatinCodepoint(cp)) |ascii| {
            out[w] = ascii;
            w += 1;
        } else {
            // Preserve non-Latin UTF-8 codepoints (CJK e.g. 气泡音, Cyrillic, etc.)
            if (w + seq_len <= out.len) {
                @memcpy(out[w .. w + seq_len], input[r - seq_len .. r]);
                w += seq_len;
            }
        }
    }
    return w;
}

fn foldLatinCodepoint(cp: u21) ?u8 {
    return switch (cp) {
        // Basic Latin-1 Supplement (À-Ö, Ø-ö, ø-ÿ)
        0x00C0...0x00C5, 0x00E0...0x00E5 => 'a',
        0x00C7, 0x00E7 => 'c',
        0x00C8...0x00CB, 0x00E8...0x00EB => 'e',
        0x00CC...0x00CF, 0x00EC...0x00EF => 'i',
        0x00D1, 0x00F1 => 'n',
        0x00D2...0x00D6, 0x00D8, 0x00F2...0x00F6, 0x00F8 => 'o',
        0x00D9...0x00DC, 0x00F9...0x00FC => 'u',
        0x00DD, 0x00FD, 0x00FF => 'y',

        // Latin Extended-A (Ă/ă, Đ/đ, Ĩ/ĩ, Ũ/ũ, Ơ/ơ, Ư/ư)
        0x0100...0x0105 => 'a',
        0x0106...0x010D => 'c',
        0x010E...0x0111 => 'd', // includes Đ (0x0110) and đ (0x0111)!
        0x0112...0x011B => 'e',
        0x0128...0x0131 => 'i',
        0x0143...0x0148 => 'n',
        0x014C...0x0151 => 'o',
        0x0168...0x0173 => 'u',
        0x0176...0x0178 => 'y',
        0x01A0, 0x01A1 => 'o', // Ơ, ơ
        0x01AF, 0x01B0 => 'u', // Ư, ư

        // Latin Extended Additional — Complete Vietnamese precomposed vowels (U+1EA0..U+1EF9)
        0x1EA0...0x1EB7 => 'a',
        0x1EB8...0x1EC7 => 'e',
        0x1EC8...0x1ECB => 'i',
        0x1ECC...0x1EE3 => 'o',
        0x1EE4...0x1EF1 => 'u',
        0x1EF2...0x1EF9 => 'y',

        else => null,
    };
}

/// Extract lowercase ASCII/UTF-8 word-initial acronym (e.g. "cai dat he thong" -> "cdht",
/// "adobe lightroom classic" -> "alc").
pub fn extractAcronym(folded: []const u8, out: []u8) usize {
    var w: usize = 0;
    var at_word_start = true;
    for (folded) |ch| {
        const is_sep = (ch == ' ' or ch == '-' or ch == '_' or ch == '.' or ch == '&' or ch == '/');
        if (is_sep) {
            at_word_start = true;
        } else if (at_word_start) {
            if (w < out.len) {
                out[w] = ch;
                w += 1;
            }
            at_word_start = false;
        }
    }
    return w;
}

pub fn fnv1a64(bytes: []const u8) u64 {
    var h: u64 = 0xcbf29ce484222325;
    for (bytes) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h;
}

test "vietnamese diacritic folding and acronym" {
    var buf: [128]u8 = undefined;
    const n1 = foldUtf8("Cài đặt hệ thống", &buf);
    try std.testing.expectEqualStrings("cai dat he thong", buf[0..n1]);

    var acr: [32]u8 = undefined;
    const a1 = extractAcronym(buf[0..n1], &acr);
    try std.testing.expectEqualStrings("cdht", acr[0..a1]);

    const n2 = foldUtf8("Đồng hồ & Ảnh & Điện thoại & 气泡音", &buf);
    try std.testing.expectEqualStrings("dong ho & anh & dien thoai & 气泡音", buf[0..n2]);

    // NFD decomposed 'A' + combining hook above (U+0309) -> "a"
    const n3 = foldUtf8("A\xCC\x89nh", &buf);
    try std.testing.expectEqualStrings("anh", buf[0..n3]);
}
