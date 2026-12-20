"""Write the fixture Sketch document the reader's tests open: `write(path)` zips it to a `.sketch` file.

The document holds what a builder draws on Apple's iOS 27 UI kit. `SWATCHES` and `TEXT_STYLES` are its
content, named as the kit names them. The rest is the frame Sketch's file format asks for, from
https://developer.sketch.com/file-format/ and the JSON Schema it links, read on 2026-12-14. A Sketch
document is a ZIP archive holding `document.json`, `meta.json`, `user.json`, and one JSON file per page.
A test changes a value by passing `swatches=` before it writes the file.
"""

import json
import zipfile

KIT = "C4648B33-1215-43AD-851E-D785ECD1113D"
KIT_NAME = "Apple iOS 27 UI Kit"
PAGE = "00000000-0000-4000-8000-0000000000AA"
ICON = "00000000-0000-4000-8000-0000000000AB"
# Sketch 2026.3.1 wrote the iOS 27 UI kit's meta.json with document version 196, read on 2026-12-14.
VERSION = 196
APP_VERSION = "2026.3.1"

# Name, red, green, blue, and alpha from 0 to 255 and 0 to 1, as the builder drew them.
SWATCHES = {
    "Backgrounds/Light/Primary": (255, 255, 255, 1),
    "Backgrounds/Light/Secondary": (242, 242, 247, 1),
    "Separators/Light/Opaque": (198, 198, 200, 1),
    "Labels/Light/1 Primary": (0, 0, 0, 1),
    "Labels/Light/2 Secondary": (60, 60, 67, 0.8),
    "Accent/Light": (0, 102, 204, 1),
    "Backgrounds/Dark - Base/Primary": (0, 0, 0, 1),
    "Backgrounds/Dark - Base/Secondary": (28, 28, 30, 1),
    "Labels/Dark/1 Primary": (255, 255, 255, 1),
    "Labels/Dark/2 Secondary": (235, 235, 245, 0.6),
    "Accent/Dark": (77, 163, 255, 1),
    "Labels/Light - Increase Contrast/1 Primary": (0, 0, 0, 1),
    "Accent/Light - Increase Contrast": (0, 76, 153, 1),
    "System Colors/Light/8 Blue": (0, 136, 255, 1),
}
# A swatch the builder took from Apple's kit library, so the document holds it as a foreign swatch.
LIBRARY_SWATCHES = {"Separators/Dark/Opaque": (56, 56, 58, 1)}
# Name, PostScript font name, size, and line height in points.
TEXT_STYLES = (
    ("01 LargeTitle/1 Default", "SFPro-Regular", 34, 41),
    ("06 Body/1 Default", "SFPro-Regular", 17, 22),
    ("Brand/Display", "Brand-Regular", 28, None),
)
LIBRARY_TEXT_STYLES = (("09 Footnote/1 Default", "SFPro-Regular", 13, 18),)


class _Ids:
    def __init__(self):
        self.count = 0

    def __call__(self):
        self.count += 1
        return f"00000000-0000-4000-8000-{self.count:012d}"


def _color(red, green, blue, alpha):
    return {"_class": "color", "alpha": alpha, "blue": round(blue / 255, 6), "green": round(green / 255, 6),
            "red": round(red / 255, 6)}


def _style(uid, text=None):
    style = {
        "_class": "style", "do_objectID": uid(), "borderOptions": {
            "_class": "borderOptions", "isEnabled": True, "dashPattern": [], "lineCapStyle": 0, "lineJoinStyle": 0},
        "startMarkerType": 0, "endMarkerType": 0, "miterLimit": 10, "windingRule": 1, "innerShadows": [],
        "colorControls": {"_class": "colorControls", "isEnabled": False, "brightness": 0, "contrast": 1, "hue": 0,
                          "saturation": 1},
        "fills": [], "borders": [], "shadows": [],
    }
    if text:
        style["textStyle"] = text
    return style


def _text_style(name, font, size, line):
    attributes = {"MSAttributedStringColorAttribute": _color(0, 0, 0, 1),
                  "MSAttributedStringFontAttribute": {"_class": "fontDescriptor", "attributes": {"name": font, "size": size}}}
    if line:
        attributes["paragraphStyle"] = {"_class": "paragraphStyle", "maximumLineHeight": line, "minimumLineHeight": line}
    return {"_class": "textStyle", "verticalAlignment": 0, "encodedAttributes": attributes}


def _shared_style(uid, name, font, size, line):
    return {"_class": "sharedStyle", "do_objectID": uid(), "name": name, "value": _style(uid, _text_style(name, font, size, line))}


def _swatch(uid, name, value):
    return {"_class": "swatch", "do_objectID": uid(), "name": name, "value": _color(*value)}


def _rect(width, height):
    return {"_class": "rect", "constrainProportions": False, "height": height, "width": width, "x": 0, "y": 0}


def _layer(uid, kind, name, width, height, **extra):
    return {
        "_class": kind, "do_objectID": uid(), "name": name, "booleanOperation": -1,
        "exportOptions": {"_class": "exportOptions", "exportFormats": [], "includedLayerIds": [], "layerOptions": 0,
                          "shouldTrim": False},
        "frame": _rect(width, height), "isFixedToViewport": False, "isFlippedHorizontal": False,
        "isFlippedVertical": False, "isLocked": False, "isTemplate": False, "isVisible": True,
        "layerListExpandedType": 0, "nameIsFixed": False, "resizingConstraint": 63, "resizingType": 0, "rotation": 0,
        "shouldBreakMaskChain": False, **extra,
    }


def _point(x, y):
    return {"_class": "curvePoint", "cornerRadius": 0, "cornerStyle": 0, "curveFrom": f"{{{x}, {y}}}",
            "curveTo": f"{{{x}, {y}}}", "hasCurveFrom": False, "hasCurveTo": False, "curveMode": 1, "point": f"{{{x}, {y}}}"}


def _shape(uid, kind, name, width, height, shadow=False):
    style = _style(uid)
    if shadow:
        style["shadows"] = [{"_class": "shadow", "isEnabled": True, "blurRadius": 8, "offsetX": 0, "offsetY": 4,
                             "spread": 0, "color": _color(0, 0, 0, 0.3),
                             "contextSettings": {"_class": "graphicsContextSettings", "blendMode": 0, "opacity": 1}}]
    return _layer(uid, kind, name, width, height, style=style, edited=False, isClosed=True, pointRadiusBehaviour=1,
                  points=[_point(0, 0), _point(1, 0), _point(1, 1), _point(0, 1)])


def _text(uid, name, width, height):
    words = "Look"
    return _layer(uid, "text", name, width, height, style=_style(uid, _text_style(name, "SFPro-Regular", 96, None)),
                  attributedString={"_class": "attributedString", "string": words, "attributes": [
                      {"_class": "stringAttribute", "location": 0, "length": len(words), "attributes": {
                          "MSAttributedStringFontAttribute": {"_class": "fontDescriptor",
                                                              "attributes": {"name": "SFPro-Regular", "size": 96}}}}]},
                  automaticallyDrawOnUnderlyingPath=False, dontSynchroniseWithSymbol=False,
                  glyphBounds=f"{{{{0, 0}}, {{{width}, {height}}}}}", lineSpacingBehaviour=2, textBehaviour=0)


def _ruler():
    return {"_class": "rulerData", "base": 0, "guides": []}


def files(swatches=None, text_styles=None, color_space=1):
    """Each file of the document, by its path in the archive."""
    uid = _Ids()
    swatches = SWATCHES if swatches is None else swatches
    text_styles = TEXT_STYLES if text_styles is None else text_styles
    icon = _layer(uid, "artboard", "App Icon", 1024, 1024,
                  backgroundColor=_color(255, 255, 255, 1), hasBackgroundColor=False, hasClickThrough=False,
                  horizontalRulerData=_ruler(), verticalRulerData=_ruler(), includeBackgroundColorInExport=False,
                  isFlowHome=False, resizesContent=False,
                  layers=[_shape(uid, "oval", "1 Sun", 400, 400, shadow=True), _shape(uid, "shapePath", "2 Horizon", 1024, 200),
                          _text(uid, "3 Name", 600, 120)])
    icon["do_objectID"] = ICON
    page = _layer(uid, "page", "Icon", 0, 0, hasClickThrough=True, horizontalRulerData=_ruler(),
                  verticalRulerData=_ruler(), layers=[icon])
    page["do_objectID"] = PAGE
    document = {
        "_class": "document", "do_objectID": uid(), "colorSpace": color_space, "currentPageIndex": 0,
        "assets": {"_class": "assetCollection", "do_objectID": uid(), "colorAssets": [], "gradientAssets": [], "images": [],
                   "colors": [], "gradients": [], "exportPresets": []},
        "fontReferences": [], "foreignLayerStyles": [], "foreignSymbols": [], "perDocumentLibraries": [],
        "foreignSwatches": [{"_class": "MSImmutableForeignSwatch", "do_objectID": uid(), "libraryID": KIT,
                             "sourceLibraryName": KIT_NAME, "symbolPrivate": False, "remoteSwatchID": uid(),
                             "localSwatch": _swatch(uid, name, value)} for name, value in LIBRARY_SWATCHES.items()],
        "foreignTextStyles": [{"_class": "MSImmutableForeignTextStyle", "libraryID": KIT, "sourceLibraryName": KIT_NAME,
                               "symbolPrivate": False, "remoteStyleID": uid(), "localSharedStyle": _shared_style(uid, *style)}
                              for style in LIBRARY_TEXT_STYLES],
        "layerStyles": {"_class": "sharedStyleContainer", "do_objectID": uid(), "objects": []},
        "layerTextStyles": {"_class": "sharedTextStyleContainer", "do_objectID": uid(),
                            "objects": [_shared_style(uid, *style) for style in text_styles]},
        "sharedSwatches": {"_class": "swatchContainer", "do_objectID": uid(),
                           "objects": [_swatch(uid, name, value) for name, value in swatches.items()]},
        "pages": [{"_class": "MSJSONFileReference", "_ref_class": "MSImmutablePage", "_ref": f"pages/{PAGE}"}],
    }
    created = {"commit": "", "appVersion": APP_VERSION, "build": 0, "app": "com.bohemiancoding.sketch3",
               "compatibilityVersion": 99, "version": VERSION, "variant": "NONAPPSTORE"}
    meta = {**created, "pagesAndArtboards": {PAGE: {"name": "Icon", "artboards": {ICON: {"name": "App Icon"}}}},
            "autosaved": 0, "created": created, "saveHistory": [f"NONAPPSTORE.{created['build']}"]}
    user = {"document": {"pageListHeight": 100, "pageListCollapsed": 0}}
    return {"document.json": document, "meta.json": meta, "user.json": user, f"pages/{PAGE}.json": page}


def write(path, **changes):
    """Zip the document to `path`, as Sketch's file-format page says `zip -r -X` does."""
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
        for name, value in files(**changes).items():
            archive.writestr(zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0)), json.dumps(value, indent=2) + "\n")
    return path
