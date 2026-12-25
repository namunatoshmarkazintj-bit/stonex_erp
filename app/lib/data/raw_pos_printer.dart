/// Chekni printer drayverisiz, to'g'ridan-to'g'ri ESC/POS buyruqlari bilan
/// termal printerga (POS-80) yuborish. Faqat Windows'da ishlaydi; boshqa
/// platformalarda [RawPosPrinter.isSupported] false qaytaradi.
library;

export 'raw_pos_printer_stub.dart'
    if (dart.library.ffi) 'raw_pos_printer_io.dart';
