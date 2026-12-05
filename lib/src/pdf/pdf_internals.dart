// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// The low-level PDF object types (dictionaries, arrays, numbers, streams and
// generic indirect objects) are not exported by package:pdf/pdf.dart, but a
// custom PdfFont needs them to write its CIDFont, FontDescriptor, font file
// and ToUnicode objects. They are imported here, in one place, so a change
// in pdf's internal layout only touches this file. pdf is pinned to ^3.13.1.
// ignore_for_file: implementation_imports

export 'package:pdf/src/pdf/format/array.dart' show PdfArray;
export 'package:pdf/src/pdf/format/base.dart' show PdfDataType;
export 'package:pdf/src/pdf/format/dict.dart' show PdfDict;
export 'package:pdf/src/pdf/format/dict_stream.dart' show PdfDictStream;
export 'package:pdf/src/pdf/format/indirect.dart' show PdfIndirect;
export 'package:pdf/src/pdf/format/num.dart' show PdfNum;
export 'package:pdf/src/pdf/format/string.dart' show PdfString;
export 'package:pdf/src/pdf/obj/object.dart' show PdfObject;
