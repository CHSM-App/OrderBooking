/// A name as saved: trimmed, each word's first letter capital, the rest as
/// typed ("abc traders" -> "Abc Traders", "ABC" stays). Mirrors titleCase in
/// backend/src/lib/validate.js, which does the same to every name it stores.
String titleCase(String input) =>
    input.trim().replaceAllMapped(RegExp(r'(^|\s)(\p{Ll})', unicode: true), (m) => '${m[1]}${m[2]!.toUpperCase()}');
