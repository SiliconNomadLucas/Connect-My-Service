"""make_qr.py - render a URL as a PNG QR code. ASCII-only source.

Usage: python make_qr.py "<text>" "<output.png>" [scale]
Requires: segno (pip install segno). Exits 3 if segno is unavailable.
"""
import sys

def main() -> int:
    if len(sys.argv) < 3:
        sys.stderr.write("usage: make_qr.py <text> <output.png> [scale]\n")
        return 2
    text = sys.argv[1]
    out = sys.argv[2]
    scale = int(sys.argv[3]) if len(sys.argv) > 3 else 7
    try:
        import segno  # noqa: F401
    except ImportError:
        sys.stderr.write("segno-missing\n")
        return 3

    import segno

    qr = segno.make(text, error="m")
    qr.save(out, scale=scale, border=4, dark="#111111", light="#ffffff")
    print(out)
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
