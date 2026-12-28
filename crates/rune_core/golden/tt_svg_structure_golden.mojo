from rune_core.svg_limits import SvgLimits
from rune_core.svg_structure import validate_svg_structure


def _emit(raw: String):
    var error = validate_svg_structure(raw, SvgLimits.default())
    if error:
        print("error:" + error.value().display())
    else:
        print("ok")


def main():
    _emit("<svg><title lang='en' data-label='check'>A &amp; B</title><g><path/></g></svg>")
    _emit("<svg><script/></svg>")
    _emit("<svg><svg/></svg>")
    _emit("<svg><path><g/></path></svg>")
    _emit("<svg><g></svg>")
    _emit("<svg><title>text</title></svg>")
    _emit("<svg><path d='M0 0' href='#x'/></svg>")
    _emit("<svg><title style='color:red'>text</title><path/></svg>")
    _emit("<svg><circle cx='-5px' cy='+2.5' r='3e1'/></svg>")
    _emit("<svg><circle cx='oops' r='1'/></svg>")
    _emit("<svg><circle r='-2'/></svg>")
    _emit("<svg><circle r='5000'/></svg>")
    _emit("<svg><circle r='1e39'/></svg>")
    _emit("<svg><rect x='-2' y='3px' width='4' height='5'/><line x1='0' y1='1' x2='2' y2='3'/></svg>")
    _emit("<svg><rect width='-1'/></svg>")
    _emit("<svg><line x1='5000'/></svg>")
    _emit("<svg><polyline points='0,0 10,0 10,10'/><polygon points='1 1 2 2'/></svg>")
    _emit("<svg><polyline/></svg>")
    _emit("<svg><polygon points='0 0 1'/></svg>")
    _emit("<svg><polyline points='0 0 1 nope'/></svg>")
    _emit("<svg><polygon points='0 0 5000 2'/></svg>")
    _emit("<svg viewBox='-10 2 20 10'><rect width='20' height='10'/></svg>")
    _emit("<svg viewBox='0 0 10'/><path/>")
    _emit("<svg viewBox='a 0 10 10'><path/></svg>")
    _emit("<svg viewBox='0 0 0 10'><path/></svg>")
    _emit("<svg viewBox='0 0 5000 10'><path/></svg>")
