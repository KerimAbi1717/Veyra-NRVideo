// Kerim edition of FullscreenFrameStats (GPL-3.0, from Veyra): one small rounded FPS number.
// No panel: every pixel outside the digits and their thin dark edge is discarded, so the
// picture stays visible. The root constants keep the original layout and content.
cbuffer FrameStats : register(b0) {
    uint2 origin;
    uint scale;
    float ink;
    uint4 glyphs[5];
};

static const uint kDigits[10] = {31599, 29874, 31183, 29647, 5101, 29671, 31719, 4687, 31727, 29679};

float4 vsMain(uint vertex : SV_VertexID) : SV_Position {
    const float2 corners[3] = {float2(-1, -1), float2(-1, 3), float2(3, -1)};
    return float4(corners[vertex], 0, 1);
}

uint Slot(uint i) { return (glyphs[i / 8][(i / 2) % 4] >> ((i % 2) * 16)) & 0x7FFF; }

int DigitOf(uint g) {
    [unroll] for (int d = 0; d < 10; ++d) if (g == kDigits[d]) return d;
    return -1;
}

// Rounded number after the 4-character label ("SUB " / "OUT "); -1 when the row shows "--".
int RowNumber(uint row) {
    int value = 0;
    bool any = false;
    [loop] for (uint i = 4; i < 12; ++i) {
        const int d = DigitOf(Slot(row * 12 + i));
        if (d < 0) {
            if (!any) return -1;
            return DigitOf(Slot(row * 12 + i + 1)) >= 5 ? value + 1 : value; // the ".x" tenth
        }
        value = value * 10 + d;
        any = true;
    }
    return any ? value : -1;
}

// Panel width in cells, as FullscreenFrameStats::layout computes it.
uint PanelCells() {
    uint longest = 0;
    [loop] for (uint i = 0; i < 37; ++i)
        if (Slot(i) != 0) longest = max(longest, i < 24 ? i % 12 + 1 : i - 23);
    return longest * 4 + 5;
}

bool Lit(int2 p, uint number, uint count, uint cell) {
    if (p.x < 0 || p.y < 0) return false;
    const uint2 c = uint2(p) / cell;
    if (c.y >= 5 || c.x % 4 == 3 || c.x / 4 >= count) return false;
    uint shift = count - 1 - c.x / 4;
    [loop] while (shift > 0) { number /= 10; --shift; }
    return (kDigits[number % 10] >> (c.y * 3 + 2 - c.x % 4)) & 1;
}

float4 psMain(float4 position : SV_Position) : SV_Target {
    int number = RowNumber(1);          // on screen
    if (number < 0) number = RowNumber(0); // submitted, when the screen rate is unknown
    if (number < 0) discard;
    const uint n = min(uint(max(number, 0)), 9999u);
    const uint count = n >= 1000 ? 4 : n >= 100 ? 3 : n >= 10 ? 2 : 1;
    const uint cell = max(1u, scale * 3 / 2); // 15 px tall digits at 1440p
    const int width = int((count * 4 - 1) * cell);
    const int2 start = int2(origin) + int2(int(PanelCells() * scale) - width - 1, 1);
    const int2 p = int2(position.xy) - start;
    if (Lit(p, n, count, cell)) return float4((ink * 0.72).xxx, 1);
    [unroll] for (int y = -1; y <= 1; ++y)
        [unroll] for (int x = -1; x <= 1; ++x)
            if (Lit(p + int2(x, y), n, count, cell)) return float4(0, 0, 0, 1);
    discard;
    return 0;
}
