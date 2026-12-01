"""Build a Flintlock appearance from two shipped, race-matched Akimbo firearm DATs."""
import argparse
import hashlib
import struct
from pathlib import Path


def require(ok, message):
    if not ok:
        raise ValueError(message)


def chunks(data):
    offset = depth = 0
    while offset < len(data):
        word, = struct.unpack_from("<I", data, offset + 4)
        kind = word & 127
        size = ((word >> 7) & 0x7ffff) * 16
        require(16 <= size <= len(data) - offset, "Invalid DAT section")
        yield kind, data[offset:offset+4], data[offset:offset+size]
        depth += (kind == 1) - (kind == 0)
        require(depth >= 0, "Invalid DAT directory")
        offset += size
    require(depth == 0, "Unclosed DAT directory")


def section(template, body):
    body += bytes(-len(body) % 16)
    flags, = struct.unpack_from("<I", template, 4)
    size = 1 + len(body) // 16
    return template[:4] + struct.pack("<I", (flags & ~(0x7ffff << 7)) | size << 7) + template[8:16] + body


def table(mesh, field):
    start, words = struct.unpack_from("<IH", mesh, field)
    return mesh[2*start:2*(start+words)]


def draw_hand(commands, first, count, new_first):
    """Keep a hand's indexed triangles, including triangle strips and their UVs."""
    result = bytearray()
    offset = 0
    while offset < len(commands):
        op, = struct.unpack_from("<H", commands, offset)
        if op == 0xffff:
            require(offset + 2 == len(commands), "Unexpected draw terminator")
            return result
        if op in (0x8000, 0x8010):
            end = offset + (18 if op == 0x8000 else 46)
            result.extend(commands[offset:end])
        else:
            require(op in (0x54, 0x5453), f"Unsupported draw command {op:#x}")
            n, = struct.unpack_from("<H", commands, offset + 2)
            start = offset + 4
            length = 30*n if op == 0x54 else 30+10*(n-1)
            end = start + length
            require(n > 0 and end <= len(commands), "Invalid triangle batch")
            kept = bytearray()
            step = 30 if op == 0x54 else length
            for pos in range(start, end, step):
                row = bytearray(commands[pos:pos+step])
                indices = [0, 2, 4, *range(30, step, 10)]
                ids = [struct.unpack_from("<H", row, i)[0] for i in indices]
                inside = [first <= v < first+count for v in ids]
                require(all(inside) or not any(inside), "Triangle crosses hand meshes")
                if all(inside):
                    for i, v in zip(indices, ids):
                        struct.pack_into("<H", row, i, v-first+new_first)
                    kept.extend(row)
            if kept:
                result.extend(struct.pack("<HH", op, len(kept)//30 if op == 0x54 else n))
                result.extend(kept)
        offset = end
    raise ValueError("Missing draw terminator")


def joined_mesh(main, sub, *, hanger=False):
    # The firing mesh has rigid main and two-bone sub vertices. The pelvis hanger
    # has two rigid halves. Each donor already carries its fitted grip and holster.
    template = main or sub
    header = bytearray(template[16:80])
    palette = table(template[16:], 12)
    draw, bindings, coords = bytearray(), bytearray(), bytearray()
    counts = []
    for side, raw in enumerate((main, sub)):
        if raw is None:
            counts.append(0)
            continue
        body = raw[16:]
        require(table(body, 12) == palette, "Incompatible race bone palettes")
        rigid, blended = struct.unpack("<HH", table(body, 18))
        if hanger:
            require(blended == 0 and rigid % 2 == 0, "Unexpected hanger geometry")
            count = rigid // 2
            start = side*count
            vstart, vlength = 24*start, 24*count
        else:
            require(rigid == blended and rigid > 0, "Expected a paired firing mesh")
            count = rigid
            start = side*rigid
            vstart, vlength = 24*start, (56 if side else 24)*count
        draw.extend(draw_hand(table(body, 6), start, count, sum(counts)))
        bindings.extend(table(body, 24)[4*start:4*(start+count)])
        coords.extend(table(body, 30)[vstart:vstart+vlength])
        counts.append(count)
    draw.extend(b"\xff\xff")
    layers = (sum(counts), 0) if hanger else counts
    for field, data in ((6, draw), (12, palette), (18, struct.pack("<HH", *layers)),
                        (24, bindings), (30, coords)):
        struct.pack_into("<IH", header, field, len(header)//2, len(data)//2)
        header.extend(data)
    for field in (36, 46):
        struct.pack_into("<I", header, field, len(header)//2)
    return section(template, header)


class Gun:
    def __init__(self, data):
        self.rows = list(chunks(data))
        self.parts = {(k, n): raw for k, n, raw in self.rows}
        require(self.parts[0x45, b"info"][30] == 7 and (42, b"wep7") in self.parts,
                "Expected a compact Akimbo firearm")
        self.rig = self.rows[0][1][2:]


def compose(main, sub):
    require(main or sub, "At least one firearm is required")
    base = main or sub
    if main and sub:
        require(main.rig == sub.rig, "Main and Sub use different race rigs")
        if main.rows == sub.rows:
            return b"".join(raw for _, _, raw in main.rows)
    meshes = {}
    textures = []
    renames = {}
    if sub:
        # DATs with two different skins sometimes reuse the same internal texture
        # name. Give the imported texture a content-derived name in every draw list.
        off_draws = table(sub.parts[42, b"wep2"][16:], 6)
        for kind, name, raw in sub.rows:
            tex = raw[17:33]
            if kind != 32 or b"\x00\x80"+tex not in off_draws:
                continue
            if any(k == 32 and other[16:] == raw[16:] for k, _, other in base.rows):
                continue
            alias = b"ssfl"+hashlib.sha256(raw[16:]).hexdigest()[:12].encode()
            renames[tex] = alias
            textures.append(b"f%03x" % len(textures) + raw[4:17] + alias + raw[33:])

    def hand_part(gun, name, off=False):
        if not gun:
            return None
        raw = gun.parts[42, name]
        if off:
            for old, new in renames.items():
                raw = raw.replace(b"\x00\x80"+old, b"\x00\x80"+new)
        return raw

    for name in (b"wep2", b"wep6"):
        meshes[name] = joined_mesh(hand_part(main, name), hand_part(sub, name, True), hanger=name == b"wep6")
    for gun, name in ((main, b"wep8"), (sub, b"wep7")):
        meshes[name] = hand_part(gun, name, gun is sub)
    output = []
    for kind, name, raw in base.rows:
        if kind == 42 and name in meshes:
            if name == b"wep2":
                output.extend(textures)
            raw = meshes[name]
        elif sub and (kind, name) in ((0x25, b"q4m1"), (5, b"q3g2")):
            raw = sub.parts[kind, name]
        elif (not main and name == b"q3f1" or not sub and name == b"q3f2") and kind == 7:
            # Remove the single effect spawn from the standard start/spawn/end
            # routine while preserving its scheduler header and end commands.
            start, end = struct.unpack_from("<II", raw, 36)
            require(raw[start+8:start+10] == b"\x02\x04", "Unexpected muzzle scheduler")
            body = bytearray(raw[16:start+8] + raw[start+24:])
            struct.pack_into("<I", body, 24, end-16)
            raw = section(raw, body)
        if raw is not None:
            output.append(raw)
    return b"".join(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--main", type=Path)
    parser.add_argument("--sub", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    pair = compose(Gun(args.main.read_bytes()) if args.main else None,
                   Gun(args.sub.read_bytes()) if args.sub else None)
    with args.output.open("xb") as out:
        out.write(pair)
