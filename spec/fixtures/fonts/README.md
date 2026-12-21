# PDF font fixtures

The PDF specs read SourceCodePro-Regular.ttf from Ruby's RDoc Darkfish
template and pass its bytes as a Svgpng::FontFace. The fixed advance is
600 units per em of 1000, so the placement examples can check exact positions.
No font is copied into Eikogram::Svg or selected automatically at runtime.
