import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/export_style.dart';
import '../domain/page_element.dart';
import 'page_rich_text.dart';

// 표의 행·열 넣기/지우기, 칸 합치기/나누기, 고른 칸 테두리. 모두 새 표를 돌려주는 순수 함수다.

/// 고른 칸 범위(행 [r]~[rEnd]·열 [c]~[cEnd], 끝은 안 듦). 늘 합친 칸을 통째로 담는다([tableRange]).
typedef PageTableRange = ({int r, int c, int rEnd, int cEnd});

/// 한 표에 둘 수 있는 칸 수(가져오기 상한과 같다).
const int maxTableCells = 300;

/// 두 자리(행, 열)를 모서리로 하는 범위. 걸친 합친 칸이 다 들어오게 넓힌다.
PageTableRange tableRange(PageTableElement t, (int, int) a, (int, int) b) {
  var r = math.min(a.$1, b.$1), rEnd = math.max(a.$1, b.$1) + 1;
  var c = math.min(a.$2, b.$2), cEnd = math.max(a.$2, b.$2) + 1;
  for (var grew = true; grew;) {
    grew = false;
    for (final cell in t.cells) {
      final r2 = cell.r + cell.rs, c2 = cell.c + cell.cs;
      if (cell.r >= rEnd || r2 <= r || cell.c >= cEnd || c2 <= c) continue;
      if (cell.r < r || r2 > rEnd || cell.c < c || c2 > cEnd) {
        r = math.min(r, cell.r);
        rEnd = math.max(rEnd, r2);
        c = math.min(c, cell.c);
        cEnd = math.max(cEnd, c2);
        grew = true;
      }
    }
  }
  return (r: r, c: c, rEnd: rEnd, cEnd: cEnd);
}

/// [cell] 이 [range] 안인지(null = 표 전체).
bool inTableRange(PageTableRange? range, PageTableCell cell) =>
    range == null ||
    cell.r >= range.r &&
        cell.r < range.rEnd &&
        cell.c >= range.c &&
        cell.c < range.cEnd;

// ── 테두리: 칸 한 변마다 하나 ─────────────────────────────────────────

/// 칸 한 변: 가로([row])·세로 경계 번호 [at] 의 [k] 번째 칸 구간.
typedef _Side = ({bool row, int at, int k});
typedef _Stroke = ({Color stroke, double width, String? dash});

Map<_Side, _Stroke> _sidesOf(PageTableElement t) => {
  for (final l in t.lines)
    for (var k = l.from; k < l.to; k++)
      (row: l.row, at: l.at, k: k): (
        stroke: l.stroke,
        width: l.width,
        dash: l.dash,
      ),
};

/// [t] 의 테두리를 [sides] 로 바꾼다. 이어지는 같은 선은 합치고 합친 칸 안쪽은 뺀다.
PageTableElement _withSides(PageTableElement t, Map<_Side, _Stroke> sides) {
  final lines = <PageTableLine>[];
  for (final row in [true, false]) {
    final (across, along) = row ? (t.rows, t.cols) : (t.cols, t.rows);
    for (var at = 0; at <= across.length; at++) {
      var from = 0;
      _Stroke? run;
      for (var k = 0; k <= along.length; k++) {
        final now = k == along.length || t.insideMerged(row: row, at: at, k: k)
            ? null
            : sides[(row: row, at: at, k: k)];
        if (now == run) continue;
        if (run != null) {
          lines.add((
            row: row,
            at: at,
            from: from,
            to: k,
            stroke: run.stroke,
            width: run.width,
            dash: run.dash,
          ));
        }
        from = k;
        run = now;
      }
    }
  }
  return t.copyWith(lines: lines);
}

Iterable<_Side> _rangeSides(PageTableElement t, PageTableRange g) sync* {
  for (final row in [true, false]) {
    final (a, b, k0, k1) = row
        ? (g.r, g.rEnd, g.c, g.cEnd)
        : (g.c, g.cEnd, g.r, g.rEnd);
    for (var at = a; at <= b; at++) {
      for (var k = k0; k < k1; k++) {
        if (!t.insideMerged(row: row, at: at, k: k)) {
          yield (row: row, at: at, k: k);
        }
      }
    }
  }
}

/// [range] 칸들의 바깥 변·사이 변에 있는 테두리(리본에 보일 값).
List<({Color stroke, double width, String? dash})> tableRangeStrokes(
  PageTableElement t,
  PageTableRange range,
) {
  final sides = _sidesOf(t);
  return [for (final s in _rangeSides(t, range)) ?sides[s]];
}

/// 고른 칸들의 테두리. 'stroke' = 모든 변을 그 색으로(없던 변은 1pt), null = 모두 없앰, 'stroke_width' = 있는 변만.
PageTableElement strokeTableRange(
  PageTableElement t,
  PageTableRange range,
  String key,
  Object? value,
) {
  final sides = _sidesOf(t);
  for (final s in _rangeSides(t, range)) {
    final old = sides[s];
    if (key == 'stroke') {
      if (value == null) {
        sides.remove(s);
      } else {
        sides[s] = (
          stroke: value as Color,
          width: old?.width ?? 1,
          dash: old?.dash,
        );
      }
    } else if (old != null) {
      sides[s] = (
        stroke: old.stroke,
        width: (value as double).clamp(0.0, PageShapeElement.maxStrokeWidth),
        dash: old.dash,
      );
    }
  }
  return _withSides(t, sides);
}

// ── 행·열 넣기/지우기 ──────────────────────────────────────────────────
// 열은 표를 뒤집어(행 ↔ 열) 행 함수로 하고 다시 뒤집는다.

/// 자리·크기를 뗀 표 틀. 크기는 1920x1080 px.
typedef _Grid = ({
  List<double> rows,
  List<double> cols,
  List<PageTableCell> cells,
  Map<_Side, _Stroke> sides,
});

_Grid _gridOf(PageTableElement t) =>
    (rows: t.rowHeights, cols: t.colWidths, cells: t.cells, sides: _sidesOf(t));

_Grid _flip(_Grid g) => (
  rows: g.cols,
  cols: g.rows,
  cells: [
    for (final x in g.cells) (r: x.c, c: x.r, rs: x.cs, cs: x.rs, box: x.box),
  ],
  sides: {
    for (final MapEntry(:key, :value) in g.sides.entries)
      (row: !key.row, at: key.at, k: key.k): value,
  },
);

/// 바뀐 틀을 [t] 자리에 놓는다. 커져서 슬라이드 밖으로 나가면 먼저 왼쪽·위로 당기고, 그래도 넘치면 줄인다.
PageTableElement _place(PageTableElement t, _Grid g) {
  (double, List<double>) fit(
    List<double> sizes,
    List<double> edges,
    double max,
  ) {
    final length = sizes.fold(0.0, (a, b) => a + b);
    final old = edges.last - edges.first;
    if (length <= old) return (edges.first, sizes);
    final scale = math.min(1.0, math.max(old, max) / length);
    final scaled = [
      for (final s in sizes) math.max(1.0, (s * scale).floorToDouble()),
    ];
    final now = scale == 1 ? sizes : scaled;
    final total = now.fold(0.0, (a, b) => a + b);
    final end = math.max(max, edges.last);
    return (
      math.max(math.min(edges.first, 0), math.min(edges.first, end - total)),
      now,
    );
  }

  const w = PageTableElement.pxWidth, h = PageTableElement.pxHeight;
  final (left, cols) = fit(g.cols, t.xs, w);
  final (top, rows) = fit(g.rows, t.ys, h);
  final squeezed = !identical(rows, g.rows) || !identical(cols, g.cols);
  final next = t.copyWith(
    cols: cols,
    rows: rows,
    cells: [...g.cells]..sort((a, b) => a.r != b.r ? a.r - b.r : a.c - b.c),
    lines: const [],
    rect: Rect.fromLTWH(
      left / w,
      top / h,
      cols.fold(0.0, (a, b) => a + b) / w,
      rows.fold(0.0, (a, b) => a + b) / h,
    ),
  );
  // 줄어들었거나 합친 칸이 잘렸을 때만 글 높이를 다시 본다(그대로인 행이 덩달아 움직이지 않게).
  return fitTableRows(
    _withSides(next, g.sides),
    where: (c) => squeezed || c.rs > 1 || c.cs > 1,
  );
}

PageShapeElement _emptied(PageShapeElement box) =>
    box.copyWith(text: '', rich: null);

_Grid _insertRows(_Grid g, int at, int count, int like) {
  final n = g.rows.length;
  final cells = <PageTableCell>[];
  final covered = <int>{}; // 넣는 자리를 가로지르는 합친 칸이 덮는 열
  for (final x in g.cells) {
    final across = x.r < at && at < x.r + x.rs;
    if (across) covered.addAll([for (var c = x.c; c < x.c + x.cs; c++) c]);
    cells.add((
      r: x.r >= at ? x.r + count : x.r,
      c: x.c,
      rs: across ? x.rs + count : x.rs,
      cs: x.cs,
      box: x.box,
    ));
  }
  for (final x in g.cells) {
    if (like < x.r || like >= x.r + x.rs) continue;
    for (var c = x.c; c < x.c + x.cs; c++) {
      if (covered.contains(c)) continue;
      for (var i = 0; i < count; i++) {
        cells.add((r: at + i, c: c, rs: 1, cs: 1, box: _emptied(x.box)));
      }
    }
  }
  // 새로 생기는 가로 경계는 그 자리 선과 같게. 표 맨 위·아래에 넣으면 바깥 선은 바깥에 남고 안쪽은 이웃 안쪽 선처럼.
  final inner = n == 1
      ? at
      : at == 0
      ? 1
      : at == n
      ? n - 1
      : at;
  final sides = <_Side, _Stroke>{};
  for (var k = 0; k < g.cols.length; k++) {
    for (var e = 0; e <= n + count; e++) {
      final from = e < at || (e == at && at != n)
          ? e
          : e > at + count || (e == at + count && at != 0)
          ? e - count
          : inner;
      final s = g.sides[(row: true, at: from, k: k)];
      if (s != null) sides[(row: true, at: e, k: k)] = s;
    }
  }
  for (var v = 0; v <= g.cols.length; v++) {
    for (var k = 0; k < n + count; k++) {
      final from = k < at
          ? k
          : k < at + count
          ? like
          : k - count;
      final s = g.sides[(row: false, at: v, k: from)];
      if (s != null) sides[(row: false, at: v, k: k)] = s;
    }
  }
  return (
    rows: [...g.rows]..insertAll(at, List.filled(count, g.rows[like])),
    cols: g.cols,
    cells: cells,
    sides: sides,
  );
}

_Grid _deleteRows(_Grid g, int a, int b) {
  final n = g.rows.length, count = b - a;
  int move(int r) => r < a ? r : math.max(a, r - count);
  final sides = <_Side, _Stroke>{};
  for (final MapEntry(:key, :value) in g.sides.entries) {
    if (!key.row) {
      if (key.k >= a && key.k < b) continue;
      sides[(row: false, at: key.at, k: move(key.k))] = value;
    } else if (key.at < a || key.at > b) {
      sides[(row: true, at: move(key.at), k: key.k)] = value;
    }
  }
  // 지운 자리에서 만나는 두 경계: 표 바깥 선을 남기고, 가운데면 위쪽 선.
  for (var k = 0; k < g.cols.length; k++) {
    final top = g.sides[(row: true, at: a, k: k)];
    final bottom = g.sides[(row: true, at: b, k: k)];
    final s = b == n && a > 0 ? bottom : (a == 0 ? top : top ?? bottom);
    if (s != null) sides[(row: true, at: a, k: k)] = s;
  }
  return (
    rows: [...g.rows]..removeRange(a, b),
    cols: g.cols,
    cells: [
      for (final x in g.cells)
        if (move(x.r + x.rs) - move(x.r) case final rs when rs > 0)
          (r: move(x.r), c: x.c, rs: rs, cs: x.cs, box: x.box),
    ],
    sides: sides,
  );
}

/// [range] 의 행([row])·열 수만큼 앞([after] false)·뒤에 빈 행·열을 넣는다. 서식·크기는 맞닿은 행·열을 따른다.
/// 칸이 [maxTableCells] 를 넘으면 null.
PageTableElement? insertTableLines(
  PageTableElement t,
  PageTableRange range, {
  required bool row,
  required bool after,
}) {
  final (a, b) = row ? (range.r, range.rEnd) : (range.c, range.cEnd);
  final count = b - a;
  final cells = row
      ? (t.rows.length + count) * t.cols.length
      : t.rows.length * (t.cols.length + count);
  if (cells > maxTableCells) return null;
  final at = after ? b : a, like = after ? b - 1 : a;
  final g = _gridOf(t);
  return _place(
    t,
    row
        ? _insertRows(g, at, count, like)
        : _flip(_insertRows(_flip(g), at, count, like)),
  );
}

/// [range] 가 걸친 행([row])·열을 지운다. 다 지우면 null(표를 지운다). 걸친 합친 칸은 남은 만큼 줄고 글은 남는다.
PageTableElement? deleteTableLines(
  PageTableElement t,
  PageTableRange range, {
  required bool row,
}) {
  final (a, b) = row ? (range.r, range.rEnd) : (range.c, range.cEnd);
  if (b - a >= (row ? t.rows : t.cols).length) return null;
  final g = _gridOf(t);
  return _place(
    t,
    row ? _deleteRows(g, a, b) : _flip(_deleteRows(_flip(g), a, b)),
  );
}

// ── 칸 합치기/나누기 ───────────────────────────────────────────────────

/// 합칠 칸이 둘 이상인지.
bool canMergeTableRange(PageTableElement t, PageTableRange range) =>
    t.cells.where((c) => inTableRange(range, c)).length > 1;

/// 나눌 합친 칸이 있는지.
bool canSplitTableRange(PageTableElement t, PageTableRange range) =>
    t.cells.any((c) => inTableRange(range, c) && (c.rs > 1 || c.cs > 1));

/// [range] 를 칸 하나로. 채우기·맞춤은 왼쪽 위 칸, 글은 빈 칸을 빼고 줄로 이어 붙인다(글자마다 보이던 서식 유지).
PageTableElement mergeTableRange(PageTableElement t, PageTableRange range) {
  final picked = [
    for (final c in t.cells)
      if (inTableRange(range, c)) c,
  ];
  final base = picked.first.box;
  final lines = [
    for (final cell in picked)
      if (cell.box.text.trim().isNotEmpty) ..._linesAs(cell.box, base),
  ];
  final box = lines.isEmpty
      ? _emptied(base)
      : base.copyWith(
          text: lines.map((l) => l.text).join('\n'),
          rich: encodePageRich(lines),
        );
  final sides = _sidesOf(t);
  final next = t.copyWith(
    cells: [
      for (final c in t.cells)
        if (c == picked.first)
          (
            r: range.r,
            c: range.c,
            rs: range.rEnd - range.r,
            cs: range.cEnd - range.c,
            box: box,
          )
        else if (!picked.contains(c))
          c,
    ],
  );
  return fitTableRows(
    _withSides(next, sides),
    where: (c) => inTableRange(range, c),
  );
}

/// [box] 의 글 줄을 [base] 상자에 넣어도 같게 보이도록, 상자 기본값이 다른 것만 글자에 직접 지정한다.
List<PageRichLine> _linesAs(PageShapeElement box, PageShapeElement base) {
  final attrs = <String, Object>{
    if (box.fontFamily != base.fontFamily) 'font': box.fontFamily,
    if (box.fontSize != base.fontSize)
      'size': box.fontSize == box.fontSize.roundToDouble()
          ? '${box.fontSize.round()}'
          : '${box.fontSize}',
    if (box.color != base.color) 'color': colorToHex(box.color),
    if (box.bold != base.bold) 'bold': box.bold,
  };
  return [
    for (final line in pageRichLines(box))
      PageRichLine([
        for (final s in line.spans)
          (text: s.text, attrs: {...attrs, ...s.attrs}),
      ], list: line.list),
  ];
}

/// [range] 안 합친 칸을 원래 칸들로. 글은 왼쪽 위 칸에 남고, 새 칸 사이 선은 그 칸 둘레 선처럼(둘레에 선이 없으면 없음).
PageTableElement splitTableRange(PageTableElement t, PageTableRange range) {
  final sides = _sidesOf(t);
  final cells = <PageTableCell>[];
  for (final x in t.cells) {
    if (!inTableRange(range, x) || (x.rs == 1 && x.cs == 1)) {
      cells.add(x);
      continue;
    }
    final own = (r: x.r, c: x.c, rEnd: x.r + x.rs, cEnd: x.c + x.cs);
    final around = [for (final s in _rangeSides(t, own)) ?sides[s]].firstOrNull;
    for (var r = own.r; r < own.rEnd; r++) {
      for (var c = own.c; c < own.cEnd; c++) {
        final first = r == own.r && c == own.c;
        cells.add((
          r: r,
          c: c,
          rs: 1,
          cs: 1,
          box: first ? x.box : _emptied(x.box),
        ));
        if (around == null) continue;
        if (r > own.r) sides[(row: true, at: r, k: c)] = around;
        if (c > own.c) sides[(row: false, at: c, k: r)] = around;
      }
    }
  }
  cells.sort((a, b) => a.r != b.r ? a.r - b.r : a.c - b.c);
  final next = t.copyWith(cells: cells);
  return fitTableRows(
    _withSides(next, sides),
    where: (c) => inTableRange(range, c),
  );
}
