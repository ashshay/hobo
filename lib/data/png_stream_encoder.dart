/// 流式 PNG 编码器：逐行写入 RGBA 像素，边压缩边产出 PNG 字节。
///
/// 「生成长图」导出超长海报时，如果一次性 `toImage(pixelRatio)` 再
/// `toByteData(png)`，整张位图会同时驻留显存/内存，只能靠压低倍率来保平安，
/// 图就糊了。这里把海报按条带栅格化后立刻编码进 zlib 流，峰值内存只跟单条带
/// 有关，于是无论多长都可以按固定宽度导出。
///
/// 只实现 PNG 必需子集：8bit RGBA、无隔行、首行 None、其余行 Up 过滤。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 把 RGBA 扫描行编码成一张完整 PNG。
class PngStreamEncoder {
  PngStreamEncoder({
    required this.width,
    required this.height,
    int compressionLevel = 4,
  }) {
    if (width <= 0 || width > 0x7FFFFFFF) {
      throw ArgumentError.value(width, 'width', 'PNG width must be in 1..2^31-1');
    }
    if (height <= 0 || height > 0x7FFFFFFF) {
      throw ArgumentError.value(
        height,
        'height',
        'PNG height must be in 1..2^31-1',
      );
    }
    if (compressionLevel < -1 || compressionLevel > 9) {
      throw ArgumentError.value(
        compressionLevel,
        'compressionLevel',
        'zlib level must be in -1..9',
      );
    }
    _out.add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    final header = Uint8List(13);
    final view = ByteData.sublistView(header);
    view.setUint32(0, width);
    view.setUint32(4, height);
    header[8] = 8; // 位深
    header[9] = 6; // 颜色类型：真彩 + alpha
    header[10] = 0; // 压缩方法
    header[11] = 0; // 过滤方法
    header[12] = 0; // 不隔行
    _writeChunk('IHDR', header);
    _zlib = ZLibEncoder(
      level: compressionLevel,
    ).startChunkedConversion(_CallbackSink(_collectCompressed));
  }

  final int width;
  final int height;

  final BytesBuilder _out = BytesBuilder(copy: false);
  final BytesBuilder _idat = BytesBuilder(copy: false);
  late final ByteConversionSink _zlib;

  Uint8List? _previous;
  Uint8List? _batchBuf;
  int _rows = 0;
  bool _finished = false;

  static const int _idatChunkSize = 1 << 20;
  static const int _zlibBatchTarget = 128 * 1024;

  /// 追加 [rowCount] 行 RGBA 像素（每行 `width * 4` 字节，行内按 R,G,B,A 排列）。
  ///
  /// 可以按条带分多次调用，只要累计行数正好等于 [height]。数据不足、未按行对齐或
  /// 超出行数会直接抛错，避免悄悄导出一张缺行/串行的图。
  void addRgbaRows(Uint8List rgba, {int? rowCount}) {
    if (_finished) throw StateError('PNG 已经结束，不能再写入像素');
    final rowBytes = width * 4;
    if (rowCount == null && rgba.length % rowBytes != 0) {
      throw ArgumentError(
        'RGBA 数据长度（${rgba.length}）不是单行字节数（$rowBytes）的整数倍',
      );
    }
    final rows = rowCount ?? rgba.length ~/ rowBytes;
    if (rows < 0 || _rows + rows > height) {
      throw ArgumentError('写入行数超过 PNG 高度（$height）');
    }
    if (rgba.length < rows * rowBytes) {
      throw ArgumentError(
        'RGBA 数据不足：需要 ${rows * rowBytes} 字节，实际 ${rgba.length} 字节',
      );
    }
    if (rows == 0) return;

    final previous = _previous ??= Uint8List(rowBytes);
    final stride = rowBytes + 1;
    final batchRows = (_zlibBatchTarget ~/ stride).clamp(1, rows);
    final batchSize = batchRows * stride;
    var batch = _batchBuf;
    if (batch == null || batch.length < batchSize) {
      batch = _batchBuf = Uint8List(batchSize);
    }

    var batchPos = 0;
    var offset = 0;
    for (var row = 0; row < rows; row++) {
      if (_rows == 0) {
        batch[batchPos] = 0; // None
        batch.setRange(batchPos + 1, batchPos + stride, rgba, offset);
      } else if (row == 0) {
        batch[batchPos] = 2; // Up（相对上一条带末行）
        final dstBase = batchPos + 1;
        for (var i = 0; i < rowBytes; i++) {
          batch[dstBase + i] = (rgba[offset + i] - previous[i]) & 0xFF;
        }
      } else {
        batch[batchPos] = 2; // Up（直接相对 rgba 中的前一行，免去逐行拷贝）
        final dstBase = batchPos + 1;
        final prevOffset = offset - rowBytes;
        for (var i = 0; i < rowBytes; i++) {
          batch[dstBase + i] = (rgba[offset + i] - rgba[prevOffset + i]) & 0xFF;
        }
      }
      batchPos += stride;
      _rows++;
      offset += rowBytes;
      if (batchPos == batchSize) {
        _zlib.add(Uint8List.sublistView(batch, 0, batchPos));
        batchPos = 0;
      }
    }
    if (batchPos > 0) {
      _zlib.add(Uint8List.sublistView(batch, 0, batchPos));
    }
    previous.setRange(0, rowBytes, rgba, offset - rowBytes);
  }

  /// 收尾并返回完整 PNG 字节。未写满 [height] 行时抛错。
  Uint8List finish() {
    if (_finished) throw StateError('PNG 已经结束');
    if (_rows != height) {
      throw StateError('PNG 行数不足：已写入 $_rows 行，需要 $height 行');
    }
    _finished = true;
    _zlib.close();
    _flushIdat();
    _writeChunk('IEND', const []);
    return _out.takeBytes();
  }

  void _collectCompressed(List<int> data) {
    if (data.isEmpty) return;
    _idat.add(data);
    if (_idat.length >= _idatChunkSize) _flushIdat();
  }

  void _flushIdat() {
    if (_idat.isEmpty) return;
    _writeChunk('IDAT', _idat.takeBytes());
  }

  void _writeChunk(String type, List<int> data) {
    final typeBytes = ascii.encode(type);
    _out.add(_uint32(data.length));
    _out.add(typeBytes);
    _out.add(data);
    var crc = _crc32Update(0xFFFFFFFF, typeBytes);
    crc = _crc32Update(crc, data);
    _out.add(_uint32(crc ^ 0xFFFFFFFF));
  }

  static Uint8List _uint32(int value) {
    final bytes = Uint8List(4);
    ByteData.sublistView(bytes).setUint32(0, value);
    return bytes;
  }
}

/// 把任意 `Sink<List<int>>` 适配给 zlib 的分块编码器。
class _CallbackSink implements Sink<List<int>> {
  _CallbackSink(this._onData);

  final void Function(List<int>) _onData;

  @override
  void add(List<int> data) => _onData(data);

  @override
  void close() {}
}

final List<Uint32List> _crcTables = _buildCrcTables();

List<Uint32List> _buildCrcTables() {
  final t0 = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    }
    t0[n] = c;
  }
  final t1 = Uint32List(256);
  final t2 = Uint32List(256);
  final t3 = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    t1[n] = t0[t0[n] & 0xFF] ^ (t0[n] >>> 8);
    t2[n] = t0[t1[n] & 0xFF] ^ (t1[n] >>> 8);
    t3[n] = t0[t2[n] & 0xFF] ^ (t2[n] >>> 8);
  }
  return [t0, t1, t2, t3];
}

int _crc32Update(int crc, List<int> data) {
  final t0 = _crcTables[0];
  final t1 = _crcTables[1];
  final t2 = _crcTables[2];
  final t3 = _crcTables[3];
  var c = crc & 0xFFFFFFFF;
  final len = data.length;
  var i = 0;
  final end4 = len - 3;
  while (i < end4) {
    final b0 = (c ^ data[i]) & 0xFF;
    final b1 = ((c >>> 8) ^ data[i + 1]) & 0xFF;
    final b2 = ((c >>> 16) ^ data[i + 2]) & 0xFF;
    final b3 = ((c >>> 24) ^ data[i + 3]) & 0xFF;
    c = t3[b0] ^ t2[b1] ^ t1[b2] ^ t0[b3];
    i += 4;
  }
  while (i < len) {
    c = t0[(c ^ data[i]) & 0xFF] ^ (c >>> 8);
    i++;
  }
  return c & 0xFFFFFFFF;
}
