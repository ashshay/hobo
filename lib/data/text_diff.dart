/// 文本差异（Myers diff），供「编辑历史」展示版本间的增删。
///
/// 只做纯文本字符级对比：中文按单字、英文按字符，最后把相邻同类型片段合并成
/// 可直接渲染的 run 列表。改动范围过大时退化成整段删除 + 整段新增，避免
/// 轨迹表占用过多内存。
library;

import 'dart:typed_data';

enum TextDiffOp { equal, insert, delete }

class TextDiffRun {
  const TextDiffRun(this.op, this.text);

  final TextDiffOp op;
  final String text;

  bool get isEqual => op == TextDiffOp.equal;
  bool get isInsert => op == TextDiffOp.insert;
  bool get isDelete => op == TextDiffOp.delete;
}

/// 对比 [oldText] 与 [newText]，按旧文本到新文本的顺序返回差异片段。
///
/// - `delete`：旧版本有、新版本被删掉的内容；
/// - `insert`：新版本新增的内容；
/// - `equal`：两版相同的内容。
List<TextDiffRun> diffText(String oldText, String newText) {
  if (oldText == newText) {
    return oldText.isEmpty
        ? const <TextDiffRun>[]
        : [TextDiffRun(TextDiffOp.equal, oldText)];
  }
  if (oldText.isEmpty) return [TextDiffRun(TextDiffOp.insert, newText)];
  if (newText.isEmpty) return [TextDiffRun(TextDiffOp.delete, oldText)];

  final a = Int32List.fromList(oldText.runes.toList(growable: false));
  final b = Int32List.fromList(newText.runes.toList(growable: false));

  // 先裁掉公共前后缀：微博编辑大多只动中间一小段。
  final minLen = a.length < b.length ? a.length : b.length;
  var prefix = 0;
  while (prefix < minLen && a[prefix] == b[prefix]) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < minLen - prefix &&
      a[a.length - 1 - suffix] == b[b.length - 1 - suffix]) {
    suffix++;
  }

  final midAStart = prefix;
  final midAEnd = a.length - suffix;
  final midBStart = prefix;
  final midBEnd = b.length - suffix;

  final runs = <TextDiffRun>[];
  void add(TextDiffOp op, String text) {
    if (text.isEmpty) return;
    if (runs.isNotEmpty && runs.last.op == op) {
      runs[runs.length - 1] = TextDiffRun(op, runs.last.text + text);
    } else {
      runs.add(TextDiffRun(op, text));
    }
  }

  if (prefix > 0) add(TextDiffOp.equal, String.fromCharCodes(a, 0, prefix));
  for (final run in _diffMid(
    Int32List.sublistView(a, midAStart, midAEnd),
    Int32List.sublistView(b, midBStart, midBEnd),
  )) {
    add(run.op, run.text);
  }
  if (suffix > 0) {
    add(TextDiffOp.equal, String.fromCharCodes(a, a.length - suffix, a.length));
  }
  return runs;
}

/// 对裁掉公共前后缀后的中间段跑 Myers 最短编辑脚本。
///
/// 使用紧凑三角轨迹（第 d 轮只保存 `[-d..d]` 共 `2d+1` 项，内存 O(D^2)）与
/// O(N) 区间回溯合并，避免全数组复制和逐字符拼接。
List<TextDiffRun> _diffMid(Int32List a, Int32List b) {
  final n = a.length;
  final m = b.length;
  if (n == 0) {
    return m == 0
        ? const <TextDiffRun>[]
        : [TextDiffRun(TextDiffOp.insert, String.fromCharCodes(b))];
  }
  if (m == 0) return [TextDiffRun(TextDiffOp.delete, String.fromCharCodes(a))];
  if (n + m > 4000) {
    return [
      TextDiffRun(TextDiffOp.delete, String.fromCharCodes(a)),
      TextDiffRun(TextDiffOp.insert, String.fromCharCodes(b)),
    ];
  }

  const maxD = 500;
  final limit = n + m < maxD ? n + m : maxD;
  final offset = limit + 1;
  final v = Int32List(2 * limit + 3);
  final trace = <Int32List>[];
  var found = false;
  for (var d = 0; d <= limit && !found; d++) {
    // 仅复制当前活跃对角线 [-d..d]，拷贝量缩减至 O(D^2)。
    final snap = Int32List(2 * d + 1);
    if (d > 0) {
      snap.setRange(0, 2 * d + 1, v, offset - d);
    }
    trace.add(snap);
    for (var k = -d; k <= d; k += 2) {
      int x;
      if (k == -d || (k != d && v[k - 1 + offset] < v[k + 1 + offset])) {
        x = v[k + 1 + offset];
      } else {
        x = v[k - 1 + offset] + 1;
      }
      var y = x - k;
      while (x < n && y < m && a[x] == b[y]) {
        x++;
        y++;
      }
      v[k + offset] = x;
      if (x >= n && y >= m) {
        found = true;
        break;
      }
    }
  }
  if (!found) {
    return [
      TextDiffRun(TextDiffOp.delete, String.fromCharCodes(a)),
      TextDiffRun(TextDiffOp.insert, String.fromCharCodes(b)),
    ];
  }

  // 逆序收集连续区间（每个元素记录 op + 在 a/b 中的 [start, end) 范围），
  // 最终按正序一次性 String.fromCharCodes 构造字符串（严格 O(N)）。
  final revOps = <TextDiffOp>[];
  final revStarts = <int>[];
  final revEnds = <int>[];

  void emitRev(TextDiffOp op, int start, int end) {
    if (start >= end) return;
    if (revOps.isNotEmpty && revOps.last == op && revStarts.last == end) {
      revStarts[revStarts.length - 1] = start;
    } else {
      revOps.add(op);
      revStarts.add(start);
      revEnds.add(end);
    }
  }

  var x = n;
  var y = m;
  for (var round = trace.length - 1; round >= 0; round--) {
    final vv = trace[round];
    final k = x - y;
    final int prevK;
    if (k == -round ||
        (k != round && vv[k - 1 + round] < vv[k + 1 + round])) {
      prevK = k + 1;
    } else {
      prevK = k - 1;
    }
    final prevX = (prevK + round >= 0 && prevK + round < vv.length)
        ? vv[prevK + round]
        : 0;
    final prevY = prevX - prevK;
    final diagSteps = (x - prevX) < (y - prevY) ? (x - prevX) : (y - prevY);
    if (diagSteps > 0) {
      emitRev(TextDiffOp.equal, x - diagSteps, x);
      x -= diagSteps;
      y -= diagSteps;
    }
    if (round > 0) {
      if (x == prevX) {
        emitRev(TextDiffOp.insert, y - 1, y);
        y--;
      } else {
        emitRev(TextDiffOp.delete, x - 1, x);
        x--;
      }
    }
  }

  final out = <TextDiffRun>[];
  for (var i = revOps.length - 1; i >= 0; i--) {
    final op = revOps[i];
    final src = op == TextDiffOp.insert ? b : a;
    out.add(TextDiffRun(op, String.fromCharCodes(src, revStarts[i], revEnds[i])));
  }
  return out;
}
