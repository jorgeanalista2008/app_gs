/// Minúsculas + sin acentos/ñ, para comparar texto ignorando esas
/// diferencias (ej. buscar "jose" debe encontrar "José").
String normalizeText(String? s) {
  if (s == null) return '';
  var t = s.toLowerCase().trim();
  const from = 'áéíóúñü';
  const to = 'aeiounu';
  for (int i = 0; i < from.length; i++) {
    t = t.replaceAll(from[i], to[i]);
  }
  return t;
}
