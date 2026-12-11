import 'dart:convert';

/// 100-unit native airframe art. Dart Canvas and browser Canvas consume the
/// same curves and palette. It contains constants, not live room state.
const String planeAircraftArtJson =
    r'''{"palettes":{"host":["#81efff","#167ab0","#e5faff"],"guest":["#ffc366","#b95321","#fff1c7"],"enemy":["#f06765","#8f283a","#ffb4a0"]},"paths":{
"wings":[["M",-6,-22],["C",-13,-21,-19,-12,-26,-7],["L",-47,3],["Q",-50,4,-50,10],["L",-48,21],["Q",-46,25,-41,23],["L",-10,15],["Q",0,13,10,15],["L",41,23],["Q",46,25,48,21],["L",50,10],["Q",50,4,47,3],["L",26,-7],["C",19,-12,13,-21,6,-22],["Z"]],
"body":[["M",0,-50],["C",-10,-48,-12,-32,-12,-15],["C",-12,7,-10,21,-7,36],["Q",-5,46,0,48],["Q",5,46,7,36],["C",10,21,12,7,12,-15],["C",12,-32,10,-48,0,-50],["Z"]],
"tail":[["M",-5,23],["Q",-12,31,-23,36],["Q",-27,39,-24,43],["L",-5,39],["L",5,39],["L",24,43],["Q",27,39,23,36],["Q",12,31,5,23],["Z"]],
"cockpit":[["M",0,-33],["C",-7,-32,-8,-18,-5,-10],["Q",0,-7,5,-10],["C",8,-18,7,-32,0,-33],["Z"]],
"enemyWings":[["M",-6,-22],["C",-13,-21,-19,-12,-26,-7],["L",-47,-12],["Q",-50,4,-50,10],["L",-48,21],["Q",-46,25,-41,23],["L",-10,15],["Q",0,13,10,15],["L",41,23],["Q",46,25,48,21],["L",50,10],["Q",50,4,47,-12],["L",26,-7],["C",19,-12,13,-21,6,-22],["Z"]]
}}''';

final _art = jsonDecode(planeAircraftArtJson) as Map<String, dynamic>;

final planeAircraftPalettes = (_art['palettes'] as Map<String, dynamic>)
    .map((name, colors) => MapEntry(name, (colors as List).cast<String>()));

final planeAircraftPaths = (_art['paths'] as Map<String, dynamic>).map(
    (name, path) => MapEntry(
        name,
        (path as List)
            .map((step) => (step as List).cast<Object?>())
            .toList(growable: false)));
