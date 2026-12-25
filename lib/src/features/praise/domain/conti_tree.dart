/// 콘티 폴더 트리(순수 함수). 데이터는 평면 목록 + 항목 uid → 그룹 이름 그대로이고(DB·`.wsconti` 불변),
/// 화면만 트리로 그린다. 불변식: 한 그룹의 항목은 목록에서 이어진다 — 옮길 때 실제로 재배치한다.
/// 그룹 식별 = (이름, 구간 시작 uid). 옛 콘티에서 떨어진 같은 이름은 별개 그룹이다.
library;

/// 그룹 경로: `상위/하위/하위의하위`(최대 [maxGroupDepth] 단). 데이터는 항목 uid → 경로 문자열 하나라
/// DB(`item_group`)·`.wsconti` 형식은 그대로다. 이름 안 `/` 는 입력할 때 `／` 로 바꾼다.
const maxGroupDepth = 3;

int groupDepth(String path) => '/'.allMatches(path).length + 1;

/// 앞에서 [n] 단까지의 경로. n <= 0 이면 null.
String? pathPrefix(String? path, int n) =>
    path == null || n <= 0 ? null : path.split('/').take(n).join('/');

String? groupParent(String path) => pathPrefix(path, groupDepth(path) - 1);

String groupLeaf(String path) => path.substring(path.lastIndexOf('/') + 1);

bool isUnder(String path, String prefix) =>
    path == prefix || path.startsWith('$prefix/');

/// 화면용 이름: `상위 › 하위`.
String groupLabel(String path) => path.replaceAll('/', ' › ');

/// 두 항목 사이에 들어갈 항목이 드는 그룹: 두 경로의 공통 앞부분(없으면 null).
String? commonGroupPath(String? a, String? b) {
  if (a == null || b == null) return null;
  final x = a.split('/'), y = b.split('/');
  var n = 0;
  while (n < x.length && n < y.length && x[n] == y[n]) {
    n++;
  }
  return pathPrefix(a, n);
}

/// [parent] 바로 아래 그룹들의 이름(빈 그룹 포함). parent null = 맨 위 단계.
Set<String> siblingGroupNames(
  Map<int, String> groups,
  Iterable<String> emptyGroups,
  String? parent,
) {
  final n = parent == null ? 0 : groupDepth(parent);
  return {
    for (final g in [...groups.values, ...emptyGroups])
      if (groupDepth(g) > n && (parent == null || isUnder(g, parent)))
        g.split('/')[n],
  };
}

/// 같은 경로가 이어진 구간. [name] 은 이 구간의 경로(맨 위 단계면 그냥 이름), [start] 는 목록 번호,
/// [startUid] 는 그 첫 항목 uid. 하위 그룹은 상위 구간 안에 든다.
class ContiGroupRun {
  const ContiGroupRun(this.name, this.start, this.count, this.startUid);
  final String name;
  final int start;
  final int count;
  final int startUid;
  int get end => start + count; // 끝 번호(포함 안 함)
  int get depth => groupDepth(name);
  String get label => groupLeaf(name);
  String? get parent => groupParent(name);
}

/// [depth] 단계 그룹 구간: 경로 앞 [depth] 단이 같은 이어진 항목들(그보다 얕은 항목은 구간 밖).
List<ContiGroupRun> groupRuns(
  List<int> uids,
  Map<int, String> groups, {
  int depth = 1,
}) {
  String? keyAt(int i) {
    final g = groups[uids[i]];
    return g == null || groupDepth(g) < depth ? null : pathPrefix(g, depth);
  }

  final out = <ContiGroupRun>[];
  var i = 0;
  while (i < uids.length) {
    final name = keyAt(i);
    if (name == null) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < uids.length && keyAt(j) == name) {
      j++;
    }
    out.add(ContiGroupRun(name, i, j - i, uids[i]));
    i = j;
  }
  return out;
}

/// 모든 단계의 구간(시작 번호 순, 같으면 상위 먼저).
List<ContiGroupRun> allGroupRuns(List<int> uids, Map<int, String> groups) => [
  for (var d = 1; d <= maxGroupDepth; d++) ...groupRuns(uids, groups, depth: d),
]..sort((a, b) => a.start != b.start ? a.start - b.start : a.depth - b.depth);

/// 곡 묶음: 목록에서 이어져 있고 묶음 번호([part])와 그룹 경로가 같은 항목 2개 이상(나뉜 곡을 한 곡으로 본다).
/// 번호 맵(항목 uid → 묶음 번호)에는 떨어져 나간 조각의 번호가 남을 수 있으므로 늘 [songRuns] 로 본다.
class ContiSongRun {
  const ContiSongRun(this.part, this.start, this.uids);
  final int part;
  final int start;

  /// 조각 전부(목록 순서).
  final List<int> uids;
  int get end => start + uids.length; // 끝 번호(포함 안 함)
}

/// 지금 유효한 곡 묶음(목록 순서). 떨어지거나 그룹이 갈리면 구간마다 따로고, 하나만 남으면 묶음이 아니다.
List<ContiSongRun> songRuns(
  List<int> uids,
  Map<int, String> groups,
  Map<int, int> parts,
) {
  if (parts.isEmpty) return const [];
  final out = <ContiSongRun>[];
  var i = 0;
  while (i < uids.length) {
    var j = i + 1;
    while (songPartBetween(uids, groups, parts, j) != null) {
      j++;
    }
    if (j - i > 1) {
      out.add(ContiSongRun(parts[uids[i]]!, i, uids.sublist(i, j)));
    }
    i = j;
  }
  return out;
}

/// 목록 번호 [index] 앞자리의 앞뒤가 같은 곡 묶음 안이면 그 번호, 아니면 null(곡의 맨 앞·맨 끝도 null).
int? songPartBetween(
  List<int> uids,
  Map<int, String> groups,
  Map<int, int> parts,
  int index,
) {
  if (index <= 0 || index >= uids.length) return null;
  final a = uids[index - 1], b = uids[index];
  return parts[a] == parts[b] && groups[a] == groups[b] ? parts[a] : null;
}

/// 항목마다의 화면 번호(1부터, 묶음 = 1개라 조각끼리 같다). 마지막 값 = 화면에 보일 전체 개수.
List<int> contiNumbers(
  List<int> uids,
  Map<int, String> groups,
  Map<int, int> parts,
) {
  var n = 0;
  return [
    for (var i = 0; i < uids.length; i++)
      songPartBetween(uids, groups, parts, i) == null ? ++n : n,
  ];
}

/// 안 쓰는 새 묶음 번호. 음수라 항목 uid 로 매긴 번호(불러온 콘티)와도 겹치지 않는다.
int newSongPart(Map<int, int> parts) =>
    parts.values.fold(0, (a, b) => a < b ? a : b) - 1;

/// 접기 상태 키. 빈 그룹은 [startUid] = -1.
String groupKey(String name, int startUid) => '$startUid\u0000$name';

sealed class ContiRow {
  const ContiRow();
}

class ContiHeaderRow extends ContiRow {
  const ContiHeaderRow({
    required this.name,
    required this.startUid,
    required this.start,
    required this.count,
    required this.collapsed,
    int? anchorIndex,
    int? number,
    int? unitCount,
  }) : anchorIndex = anchorIndex ?? start + count,
       number = number ?? start + 1,
       unitCount = unitCount ?? count;

  /// 그룹 경로(맨 위 단계면 이름).
  final String name;

  /// 첫 항목 uid. 빈 그룹은 -1.
  final int startUid;

  /// 항목 번호(빈 그룹은 목록 길이).
  final int start;
  final int count;
  final bool collapsed;

  /// 이 그룹 안으로 넣을 때의 목록 번호. 항목이 있는 그룹은 구간 끝, 빈 그룹은 부모 구간 끝
  /// (부모도 빈 그룹이면 그 부모의 값, 빈 최상위 그룹은 목록 길이).
  final int anchorIndex;

  /// 첫 항목의 화면 번호와 화면에 보일 개수(곡 묶음 = 1). [start]·[count] 는 항목 기준 그대로다.
  final int number;
  final int unitCount;
  bool get empty => count == 0;
  String get key => groupKey(name, startUid);
  int get depth => groupDepth(name);
  String get label => groupLeaf(name);
}

class ContiItemRow extends ContiRow {
  const ContiItemRow(this.index, this.uid, this.group, {int? number, this.song})
    : number = number ?? index + 1;
  final int index;
  final int uid;
  final String? group;

  /// 화면 번호(곡 묶음 = 1개).
  final int number;

  /// 곡 묶음의 조각이면 그 묶음, 평범한 항목이면 null.
  final ContiSongRun? song;

  /// 들여쓰기 단계(그룹 밖 0).
  int get depth => group == null ? 0 : groupDepth(group!);
}

/// 곡 묶음 한 줄(머리줄). [index]·[uid] 는 첫 조각 — 펼치면 바로 다음 행(첫 조각)과 uid 가 같다.
class ContiSongRow extends ContiItemRow {
  const ContiSongRow(
    super.index,
    super.uid,
    super.group, {
    required ContiSongRun super.song,
    required super.number,
    required this.expanded,
  });
  final bool expanded;
}

/// 화면 행 목록: 그룹마다 머리 행 + (접히지 않았으면) 소속 항목 행. 빈 그룹은 부모 그룹 구간 끝(들여쓰기 안)에
/// 머리 행만 — 빈 최상위 그룹은 맨 끝. 같은 이름 구간이 여럿이면 첫 구간에 붙고, 부모가 접히면 같이 가려진다.
/// 곡 묶음([songParts])은 [ContiSongRow] 한 줄, 번호가 [expandedSongs] 에 있으면 그 아래에 조각 행도 낸다.
List<ContiRow> contiRows(
  List<int> uids,
  Map<int, String> groups, {
  Set<String> collapsed = const {},
  List<String> emptyGroups = const [],
  Map<int, int> songParts = const {},
  Set<int> expandedSongs = const {},
}) {
  final rows = <ContiRow>[];
  final numbers = contiNumbers(uids, groups, songParts);
  final songAt = {
    for (final r in songRuns(uids, groups, songParts)) r.start: r,
  };
  final real = <String>{
    for (final u in uids)
      if (groups[u] != null)
        for (var n = 1; n <= groupDepth(groups[u]!); n++)
          pathPrefix(groups[u], n)!,
  };
  final pending = [...emptyGroups];
  late void Function(String? parent, int anchor) emitEmpties;

  void addEmpty(String e, int anchor, {required bool children}) {
    pending.remove(e);
    final isCollapsed = collapsed.contains(groupKey(e, -1));
    rows.add(
      ContiHeaderRow(
        name: e,
        startUid: -1,
        start: uids.length,
        count: 0,
        collapsed: isCollapsed,
        anchorIndex: anchor,
      ),
    );
    if (children && !isCollapsed) emitEmpties(e, anchor);
  }

  emitEmpties = (String? parent, int anchor) {
    for (final e in emptyGroups) {
      if (groupParent(e) == parent && pending.contains(e)) {
        addEmpty(e, anchor, children: true);
      }
    }
  };

  void emit(int from, int to, int depth) {
    var i = from;
    while (i < to) {
      final g = groups[uids[i]];
      if (g == null || groupDepth(g) < depth) {
        final song = songAt[i];
        final expanded = expandedSongs.contains(song?.part);
        if (song != null) {
          rows.add(
            ContiSongRow(
              i,
              uids[i],
              g,
              song: song,
              number: numbers[i],
              expanded: expanded,
            ),
          );
        }
        final end = song?.end ?? i + 1;
        if (song == null || expanded) {
          for (var k = i; k < end; k++) {
            rows.add(
              ContiItemRow(k, uids[k], g, number: numbers[k], song: song),
            );
          }
        }
        i = end;
        continue;
      }
      final prefix = pathPrefix(g, depth)!;
      var j = i + 1;
      while (j < to) {
        final h = groups[uids[j]];
        if (h == null ||
            groupDepth(h) < depth ||
            pathPrefix(h, depth) != prefix) {
          break;
        }
        j++;
      }
      final isCollapsed = collapsed.contains(groupKey(prefix, uids[i]));
      rows.add(
        ContiHeaderRow(
          name: prefix,
          startUid: uids[i],
          start: i,
          count: j - i,
          collapsed: isCollapsed,
          number: numbers[i],
          unitCount: numbers[j - 1] - numbers[i] + 1,
        ),
      );
      if (!isCollapsed) {
        emit(i, j, depth + 1);
        emitEmpties(prefix, j);
      }
      i = j;
    }
  }

  emit(0, uids.length, 1);
  emitEmpties(null, uids.length);
  // 부모가 없는 빈 그룹(정리 전)은 잃지 않게 맨 끝에 낸다.
  for (final e in emptyGroups) {
    final par = groupParent(e);
    if (pending.contains(e) &&
        !real.contains(par) &&
        !emptyGroups.contains(par)) {
      addEmpty(e, uids.length, children: true);
    }
  }
  return rows;
}

/// 놓을 자리: [index] 는 (옮기기 전) 목록 번호 앞, [group] 은 그 항목이 들 그룹(null = 그룹 밖).
typedef ContiSpot = ({int index, String? group});

/// 곡 묶음에 속한 행을 곡 앞/뒤로만 맞춘 목록 번호. 펼친 곡 줄은 어디든 곡 앞,
/// 조각 줄은 첫 조각 위 절반만 곡 앞이고 나머지는 곡 뒤.
int _songEdge(ContiItemRow row, ContiSongRun song, bool before) =>
    (row is ContiSongRow
        ? before || row.expanded
        : before && row.index == song.start)
    ? song.start
    : song.end;

/// 항목·찬양·성경 절을 [rows] 의 [rowIndex] 행 위/아래 절반([after])에 놓았을 때의 자리.
/// - 항목 행: 그 항목 앞/뒤, 그 항목의 그룹(그룹 마지막 항목 아래 절반 = 그룹 끝).
/// - 곡 묶음 줄: 곡 앞/뒤(펼친 곡 줄은 어디든 곡 앞). 조각 사이면 그 곡 안이다([songPartBetween]).
/// - 머리 행 위 절반: 머리 앞, 그 그룹의 상위(맨 위 단계면 그룹 밖 — 빠져나오는 길). 아래 절반: 그룹 맨 앞(접힌 그룹은 맨 끝).
/// - 빈 그룹 머리: 위/아래 구분 없이 안으로 — 자리는 [ContiHeaderRow.anchorIndex](빈 하위 그룹이면 부모 구간 끝).
ContiSpot resolveDrop(
  List<ContiRow> rows,
  int rowIndex,
  bool after,
  int length,
) {
  final row = rows[rowIndex];
  switch (row) {
    case ContiSongRow():
      return (index: _songEdge(row, row.song!, !after), group: row.group);
    case ContiItemRow():
      return (index: after ? row.index + 1 : row.index, group: row.group);
    case ContiHeaderRow():
      if (row.empty) return (index: row.anchorIndex, group: row.name);
      if (!after) return (index: row.start, group: groupParent(row.name));
      return (
        index: row.collapsed ? row.start + row.count : row.start,
        group: row.name,
      );
  }
}

/// 그룹 머리줄 안의 놓는 구역: 앞 형제 / 안으로 / 뒤 형제.
enum ContiDropZone { before, into, after }

/// 그룹 끌기를 거절하는 이유. self = 자기 자신·자기 하위, tooDeep = 3단 초과, noChange = 제자리(알리지 않는다).
enum ContiDropReject { self, tooDeep, noChange }

/// [resolveGroupDrop] 의 답. [reject] 가 null 이면 [spot] 이 있다.
class ContiGroupDrop {
  const ContiGroupDrop.ok(ContiSpot this.spot) : reject = null;
  const ContiGroupDrop.no(ContiDropReject this.reject) : spot = null;
  final ContiSpot? spot;
  final ContiDropReject? reject;
}

/// 그룹 머리줄 안에서 포인터가 [dy]/[height] 에 있을 때의 구역(그룹 끌기용). 빈 그룹은 늘 안으로,
/// 펼친 그룹은 위 1/3 = 앞·나머지 = 안으로, 접힌 그룹은 위/가운데/아래 1/3 = 앞/안/뒤.
ContiDropZone groupDropZone(
  double dy,
  double height, {
  required bool collapsed,
  bool empty = false,
}) {
  if (empty || height <= 0) return ContiDropZone.into;
  final r = dy / height;
  if (r < 1 / 3) return ContiDropZone.before;
  if (collapsed && r >= 2 / 3) return ContiDropZone.after;
  return ContiDropZone.into;
}

int _heightOf(String path, Iterable<String> paths) {
  var h = 1;
  for (final g in paths) {
    if (isUnder(g, path)) {
      final d = groupDepth(g) - groupDepth(path) + 1;
      if (d > h) h = d;
    }
  }
  return h;
}

/// 그룹 [run] 의 높이: 자기 1 + 가장 깊은 하위 단계 수(하위가 없으면 1). [uids] 를 주면 그 구간 항목만 센다.
/// [emptyGroups] 의 빈 하위도 센다.
int groupHeight(
  ContiGroupRun run,
  Map<int, String> groups, {
  List<int>? uids,
  Iterable<String> emptyGroups = const [],
}) => _heightOf(run.name, [
  for (final u in uids == null ? groups.keys : uids.sublist(run.start, run.end))
    if (groups[u] != null) groups[u]!,
  ...emptyGroups,
]);

/// 빈 그룹 [path] 의 높이(그 아래 빈 하위 포함).
int emptyGroupHeight(String path, Iterable<String> emptyGroups) =>
    _heightOf(path, emptyGroups);

/// 그룹을 [rows] 의 [rowIndex] 행 [zone] 에 놓을 때의 자리(트리 표준: 놓은 행 기준). 끄는 그룹은 항목이 있으면
/// [run], 빈 그룹이면 [run] = null + [emptyPath]. 답의 spot.index = 목록 번호, spot.group = 옮긴 뒤 그 그룹의
/// 상위 경로(null = 맨 위 단계).
/// - 펼친 머리줄: 위 1/3 앞 형제 · 나머지 안으로(대상 구간 맨 앞). 접힌 머리줄: 앞 형제 / 안으로(맨 끝) / 뒤 형제.
/// - 빈 그룹 머리줄: 늘 안으로(자리 = anchorIndex).
/// - 그룹 안 항목 행: 그 그룹 안으로(행 앞/뒤). 그룹 밖 항목 행: 그룹 밖 앞/뒤 ([zone] 이 into 면 뒤).
/// - 곡 묶음의 줄·조각: 곡 앞/뒤로만(가운데로 들어가지 않는다).
/// 거절: 자기 자신·자기 하위(self), 제자리(noChange), 3단 초과(tooDeep, 형제로 몰래 바꾸지 않는다).
ContiGroupDrop resolveGroupDrop(
  List<ContiRow> rows,
  int rowIndex,
  ContiDropZone zone,
  ContiGroupRun? run,
  List<int> uids,
  Map<int, String> groups, {
  String? emptyPath,
  List<String> emptyGroups = const [],
}) {
  final path = run?.name ?? emptyPath!;
  final parent = groupParent(path);
  final row = rows[rowIndex];
  final String? dest;
  final int at;
  bool self;
  switch (row) {
    case ContiItemRow():
      dest = row.group;
      final before = zone == ContiDropZone.before;
      at = row.song == null
          ? (before ? row.index : row.index + 1)
          : _songEdge(row, row.song!, before);
      self = run != null && row.index >= run.start && row.index < run.end;
    case ContiHeaderRow():
      if (row.empty) {
        dest = row.name;
        at = row.anchorIndex;
        self =
            isUnder(row.name, path) &&
            (run == null ||
                (row.anchorIndex > run.start && row.anchorIndex <= run.end));
      } else {
        final end = row.start + row.count;
        switch (zone) {
          case ContiDropZone.before:
            dest = groupParent(row.name);
            at = row.start;
          case ContiDropZone.after:
            dest = groupParent(row.name);
            at = end;
          case ContiDropZone.into:
            dest = row.name;
            at = row.collapsed ? end : row.start;
        }
        self =
            run != null &&
            row.start >= run.start &&
            row.start < run.end &&
            row.depth >= run.depth;
      }
  }
  if (run == null && dest != null && isUnder(dest, path)) self = true;
  if (run != null && at > run.start && at < run.end) self = true;
  if (self) return const ContiGroupDrop.no(ContiDropReject.self);
  if (dest == parent && (run == null || at == run.start || at == run.end)) {
    return const ContiGroupDrop.no(ContiDropReject.noChange);
  }
  final height = run == null
      ? emptyGroupHeight(path, emptyGroups)
      : groupHeight(run, groups, uids: uids, emptyGroups: emptyGroups);
  if ((dest == null ? 0 : groupDepth(dest)) + height > maxGroupDepth) {
    return const ContiGroupDrop.no(ContiDropReject.tooDeep);
  }
  return ContiGroupDrop.ok((index: at, group: dest));
}

/// 콘티 배치 한 벌(목록·그룹·'여백 없음' 표시·곡 묶음 번호). 이동 함수가 새 것을 돌려준다.
class ContiLayout {
  ContiLayout(
    this.uids,
    this.groups,
    this.noSpacer, [
    this.songParts = const {},
  ]);
  final List<int> uids;
  final Map<int, String> groups;

  /// 이 항목은 뒤 항목과 여백 없이 이어진다는 표시(`_noSpacerUids`).
  final Set<int> noSpacer;

  /// 항목 uid → 곡 묶음 번호. 유효한 묶음은 [songs].
  final Map<int, int> songParts;

  List<ContiSongRun> get songs => songRuns(uids, groups, songParts);

  ContiLayout copy() => ContiLayout(
    List.of(uids),
    Map.of(groups),
    Set.of(noSpacer),
    Map.of(songParts),
  );
}

/// [moved] (목록에서 이어진 항목들)를 (옮기기 전 번호) [insertIndex] 앞으로 옮긴다.
/// '여백 없음' 은 `_onStagingReorder` 와 같은 규칙: 블록 끝이 뒤와 이어져 있었으면 앞 항목이 그 뒤와
/// 이어지게 두고, 아니면 앞 항목 표시를 지운다. 놓은 자리 앞 항목과는 여백을 둔다.
ContiLayout moveBlock(ContiLayout layout, List<int> moved, int insertIndex) {
  final out = layout.copy();
  if (moved.isEmpty) return out;
  final first = layout.uids.indexOf(moved.first);
  if (first < 0) return out;
  final last = first + moved.length - 1;
  // 제자리(블록 안·바로 앞뒤)면 순서는 그대로다.
  if (insertIndex >= first && insertIndex <= last + 1) return out;

  final joined = out.noSpacer.remove(moved.last);
  if (!joined && first > 0) out.noSpacer.remove(layout.uids[first - 1]);
  out.uids.removeRange(first, last + 1);
  final at = insertIndex > last ? insertIndex - moved.length : insertIndex;
  out.uids.insertAll(at, moved);
  if (at > 0) out.noSpacer.remove(out.uids[at - 1]);
  return out;
}

/// 항목 하나를 [spot] 으로 옮긴다(그룹 안으로·밖으로 포함).
ContiLayout moveItemTo(ContiLayout layout, int uid, ContiSpot spot) =>
    moveItemsTo(layout, [uid], spot);

/// 항목 여러 개 [uids] 를 [spot] 으로 한 덩어리로 옮긴다(목록 순서 유지, 그룹 안으로·밖으로 포함).
/// 목록에서 이어진 것끼리는 한 블록으로 옮겨 '여백 없음' 표시가 그대로 따라가고, 떨어진 것은 블록마다 차례로 모은다.
/// 곡 묶음 가운데에 놓으면 그 곡에 들고, 곡의 맨 앞·맨 끝 바깥이면 들지 않는다. 떼어 낸 조각은 번호를
/// 지니고 있어 원래 곡 바로 옆으로 돌아오면 다시 한 곡이다.
ContiLayout moveItemsTo(
  ContiLayout layout,
  Iterable<int> uids,
  ContiSpot spot,
) {
  final order = [
    for (final u in layout.uids)
      if (uids.contains(u)) u,
  ];
  if (order.isEmpty) return layout.copy();
  final runs = <List<int>>[];
  for (final u in order) {
    if (runs.isNotEmpty &&
        layout.uids.indexOf(u) == layout.uids.indexOf(runs.last.last) + 1) {
      runs.last.add(u);
    } else {
      runs.add([u]);
    }
  }
  var cur = layout;
  // 고른 블록 안쪽에 놓으면 그 블록 앞으로 본다 — 앞 블록이 뒤 블록 사이에 끼면 항목을 잃는다.
  var target = spot.index;
  for (final run in runs) {
    final i = layout.uids.indexOf(run.first);
    if (target > i && target < i + run.length) target = i;
  }
  for (final run in runs) {
    cur = moveBlock(cur, run, target);
    target = cur.uids.indexOf(run.first) + run.length;
  }
  for (final u in order) {
    if (spot.group == null) {
      cur.groups.remove(u);
    } else {
      cur.groups[u] = spot.group!;
    }
  }
  // 옮긴 것과 그 앞뒤 이웃만 본다: 같은 묶음이던 조각 사이에 낀 항목은 그 곡에 든다.
  final at = [for (final u in order) cur.uids.indexOf(u)]..sort();
  for (final song in layout.songs) {
    final own = [
      for (var i = at.first - 1; i <= at.last + 1; i++)
        if (i >= 0 &&
            i < cur.uids.length &&
            cur.groups[cur.uids[i]] == spot.group &&
            song.uids.contains(cur.uids[i]))
          i,
    ];
    // 이미 바깥 곡에 든 묶음(앞에서 번호가 바뀜)은 건너뛴다.
    if (own.length < 2 || cur.songParts[cur.uids[own.first]] != song.part) {
      continue;
    }
    for (var i = own.first; i <= own.last; i++) {
      cur.songParts[cur.uids[i]] = song.part;
    }
  }
  return cur;
}

/// [uids] 에 곡 묶음의 조각이 하나라도 있으면 그 묶음 전체로 넓힌다.
Set<int> withWholeSongs(ContiLayout layout, Iterable<int> uids) => {
  ...uids,
  for (final song in layout.songs)
    if (song.uids.any(uids.contains)) ...song.uids,
};

/// '한 곡으로 묶기'를 못 하는 이유(위에서부터 처음 걸리는 것 하나).
enum SongBindReject {
  /// 고른 줄이 0~1개(접힌 곡 묶음은 한 줄).
  tooFew,

  /// 고른 것이 모두 한 묶음 안.
  alreadyOne,

  /// 목록에서 떨어져 있음.
  notAdjacent,

  /// 그룹(폴더)이 다름.
  differentGroup,

  /// 곡이 하나도 없음.
  noSong,
}

/// 고른 항목 [selected] 를 한 곡으로 묶을 수 없는 이유, 묶을 수 있으면 null. 이미 묶음인 조각은 통째로 센다.
/// [isSong] = 그 항목이 찬양인지, [expandedSongs] 는 [contiRows] 와 같다(고른 줄 수를 세는 데 쓴다).
SongBindReject? songBindReject(
  ContiLayout layout,
  Set<int> selected,
  bool Function(int uid) isSong, {
  Set<int> expandedSongs = const {},
}) {
  final picked = selected.intersection(layout.uids.toSet());
  final all = withWholeSongs(layout, picked);
  final hit = [
    for (final s in layout.songs)
      if (s.uids.any(picked.contains)) s,
  ];
  var lines = picked.length;
  for (final s in hit) {
    if (!expandedSongs.contains(s.part)) {
      lines -= s.uids.where(picked.contains).length - 1;
    }
  }
  if (lines < 2) return SongBindReject.tooFew;
  if (hit.length == 1 && hit.single.uids.length == all.length) {
    return SongBindReject.alreadyOne;
  }
  final first = layout.uids.indexWhere(all.contains);
  if (layout.uids.lastIndexWhere(all.contains) - first + 1 != all.length) {
    return SongBindReject.notAdjacent;
  }
  if ({for (final u in all) layout.groups[u]}.length > 1) {
    return SongBindReject.differentGroup;
  }
  return all.any(isSong) ? null : SongBindReject.noSong;
}

/// 고른 항목(걸친 묶음은 통째로)을 새 번호 하나로 묶는다. 순서·그룹·여백은 그대로.
/// [songBindReject] 가 null 일 때만 부른다.
ContiLayout bindSongs(ContiLayout layout, Iterable<int> selected) {
  final out = layout.copy();
  final part = newSongPart(layout.songParts);
  for (final u in withWholeSongs(layout, selected)) {
    out.songParts[u] = part;
  }
  return out;
}

/// 묶음 풀기: 그 묶음 조각의 번호만 지운다.
ContiLayout unbindSong(ContiLayout layout, ContiSongRun song) =>
    layout.copy()..songParts.removeWhere((u, _) => song.uids.contains(u));

/// 그룹 블록 [run](하위 그룹까지 통째로)을 [insertIndex] 앞으로 옮긴다(순서 유지, 다른 그룹과 안 섞임).
/// [setParent] 면 옮긴 뒤 상위를 [parent] 로 바꾼다(하위 구조는 그대로 따라간다). 새 상위 아래에 같은 이름이
/// 있으면(빈 그룹 [emptyGroups] 포함) 이름 뒤에 (2) 를 단다. 3단을 넘으면 아무것도 안 바꾼다.
/// 답의 path = 옮긴 뒤 그 그룹의 경로, renamed = 이름이 겹쳐 바뀌었는지.
({ContiLayout layout, String path, bool renamed}) moveGroupToNamed(
  ContiLayout layout,
  ContiGroupRun run,
  int insertIndex, {
  bool setParent = false,
  String? parent,
  List<String> emptyGroups = const [],
}) {
  final reparent = setParent && parent != run.parent;
  final height = groupHeight(
    run,
    layout.groups,
    uids: layout.uids,
    emptyGroups: emptyGroups,
  );
  if (reparent &&
      (parent == null ? 0 : groupDepth(parent)) + height > maxGroupDepth) {
    return (layout: layout.copy(), path: run.name, renamed: false);
  }
  final moved = layout.uids.sublist(run.start, run.end);
  final out = moveBlock(layout, moved, insertIndex);
  if (!reparent) return (layout: out, path: run.name, renamed: false);
  final rest = {
    for (final u in moved) u: out.groups[u]!.substring(run.name.length),
  };
  final others = Map.of(out.groups)..removeWhere((u, _) => rest.containsKey(u));
  final leaf = uniqueGroupName(
    run.label,
    siblingGroupNames(others, [
      for (final e in emptyGroups)
        if (!isUnder(e, run.name)) e,
    ], parent),
  );
  final prefix = parent == null ? leaf : '$parent/$leaf';
  for (final e in rest.entries) {
    out.groups[e.key] = '$prefix${e.value}';
  }
  return (layout: out, path: prefix, renamed: leaf != run.label);
}

ContiLayout moveGroupTo(
  ContiLayout layout,
  ContiGroupRun run,
  int insertIndex, {
  bool setParent = false,
  String? parent,
  List<String> emptyGroups = const [],
}) => moveGroupToNamed(
  layout,
  run,
  insertIndex,
  setParent: setParent,
  parent: parent,
  emptyGroups: emptyGroups,
).layout;

/// 옮긴 뒤 [path] 그룹 구간 중 항목 [uid] 가 든 것(접힘 키·펼치기·강조에 쓴다). 없으면 null.
ContiGroupRun? runAtItem(ContiLayout layout, String path, int uid) {
  final i = layout.uids.indexOf(uid);
  return groupRuns(
    layout.uids,
    layout.groups,
    depth: groupDepth(path),
  ).where((r) => r.name == path && i >= r.start && i < r.end).firstOrNull;
}

/// 위([delta] < 0)·아래로 한 칸: 같은 상위 안에서 앞·뒤의 같은 단계 그룹 블록 또는 상위 직속 항목 하나를 건너뛴다.
/// 상위 밖으로 나가야 하면(상위의 첫·끝) null — 끌어서 옮긴다. 곡 묶음은 통째로 건너뛴다.
int? groupStepIndex(ContiLayout layout, ContiGroupRun run, int delta) {
  final n = layout.uids.length;
  final neighbor = delta < 0 ? run.start - 1 : run.end;
  if (neighbor < 0 || neighbor >= n) return null;
  final g = layout.groups[layout.uids[neighbor]];
  final parent = run.parent;
  if (parent != null && (g == null || !isUnder(g, parent))) return null;
  if (g != null && groupDepth(g) >= run.depth) {
    final sib = groupRuns(
      layout.uids,
      layout.groups,
      depth: run.depth,
    ).where((r) => delta < 0 ? r.end == run.start : r.start == run.end).first;
    return delta < 0 ? sib.start : sib.end;
  }
  final song = layout.songs
      .where((s) => neighbor >= s.start && neighbor < s.end)
      .firstOrNull;
  return delta < 0 ? song?.start ?? neighbor : song?.end ?? neighbor + 1;
}

/// 새 그룹: 고른 항목 [uid] 가 있으면 그 항목이 든다. 이미 다른 그룹 안이면 그 맨 위 그룹 끝 바로 뒤로 나온다.
/// (하위 그룹은 [createSubGroupWithItems].)
ContiLayout createGroupWith(ContiLayout layout, int uid, String name) =>
    createGroupWithItems(layout, [uid], name);

/// 새 그룹에 항목 여러 개 [uids] 를 넣는다. 자리는 그중 목록에서 가장 앞 항목 자리 —
/// 그 항목이 다른 그룹 안이면 그 맨 위 그룹 끝 바로 뒤. 곡 묶음의 조각은 묶음 전체가 든다.
ContiLayout createGroupWithItems(
  ContiLayout layout,
  Iterable<int> uids,
  String name,
) {
  uids = withWholeSongs(layout, uids);
  final first = layout.uids.indexWhere(uids.contains);
  if (first < 0) return layout.copy();
  final run = groupRuns(
    layout.uids,
    layout.groups,
  ).where((r) => first >= r.start && first < r.end).firstOrNull;
  return moveItemsTo(layout, uids, (index: run?.end ?? first, group: name));
}

/// [parent] 그룹 아래에 하위 그룹 [leaf] 를 만들고 항목 [uids] 를 넣는다. 자리는 그중 [parent] 안에 있는
/// 가장 앞 항목 자리(다른 하위 그룹 안이면 그 하위 그룹 앞), 없으면 [parent] 끝. 곡 묶음의 조각은 묶음 전체가 든다.
ContiLayout createSubGroupWithItems(
  ContiLayout layout,
  ContiGroupRun parent,
  Iterable<int> uids,
  String leaf,
) {
  if (parent.depth >= maxGroupDepth) return layout.copy();
  uids = withWholeSongs(layout, uids);
  var at = parent.end;
  for (var k = parent.start; k < parent.end; k++) {
    if (uids.contains(layout.uids[k])) {
      at = k;
      break;
    }
  }
  final sub = groupRuns(
    layout.uids,
    layout.groups,
    depth: parent.depth + 1,
  ).where((r) => at >= r.start && at < r.end).firstOrNull;
  return moveItemsTo(layout, uids, (
    index: sub?.start ?? at,
    group: '${parent.name}/$leaf',
  ));
}

String? _replacePrefix(String path, ContiGroupRun run, String? newPrefix) {
  final rest = path.substring(run.name.length); // '' 또는 '/하위...'
  if (newPrefix == null) return rest.isEmpty ? null : rest.substring(1);
  return '$newPrefix$rest';
}

/// 그룹 풀기(항목은 상위에 남는다 — 맨 위 그룹이면 그룹 밖). 하위 그룹은 한 단계 올라온다.
ContiLayout ungroup(ContiLayout layout, ContiGroupRun run) {
  final out = layout.copy();
  for (var k = run.start; k < run.end; k++) {
    final u = layout.uids[k];
    final g = _replacePrefix(layout.groups[u]!, run, run.parent);
    g == null ? out.groups.remove(u) : out.groups[u] = g;
  }
  return out;
}

/// 그룹 이름 바꾸기(그 구간만, 하위 그룹은 따라온다). [leaf] 는 새 이름 한 마디.
ContiLayout renameGroup(ContiLayout layout, ContiGroupRun run, String leaf) {
  final out = layout.copy();
  final prefix = run.parent == null ? leaf : '${run.parent}/$leaf';
  for (var k = run.start; k < run.end; k++) {
    final u = layout.uids[k];
    out.groups[u] = _replacePrefix(layout.groups[u]!, run, prefix)!;
  }
  return out;
}

/// 이미 있는 그룹 이름(빈 그룹 포함)과 안 겹치게 '이름 (2)' 꼴로 만든다. [max] 자 안.
String uniqueGroupName(String name, Iterable<String> used, {int max = 12}) {
  final taken = used.toSet();
  if (!taken.contains(name)) return name;
  for (var n = 2; ; n++) {
    final tail = ' ($n)';
    final base = name.length + tail.length > max
        ? name.substring(0, max - tail.length).trimRight()
        : name;
    if (!taken.contains('$base$tail')) return '$base$tail';
  }
}

/// 비동기(읽는 사이 콘티가 바뀔 수 있음) 뒤에 놓을 자리가 아직 [group] 에 닿아 있는지.
/// 닿아 있지 않으면 그룹 밖으로 둔다(이어진 구간이 갈라지지 않게). 하위 그룹이면 닿는 데까지만 쓴다
/// (모든 앞부분 경로가 이어져야 하므로). [emptyGroups] 의 빈 그룹은 자리가 그 부모에 닿아 있을 때
/// (빈 최상위 그룹은 목록 끝일 때) 그대로 쓴다.
String? validGroupAt(
  List<int> uids,
  Map<int, String> groups,
  int index,
  String? group,
  List<String> emptyGroups,
) {
  if (group == null) return null;
  final prev = index > 0 && index <= uids.length
      ? groups[uids[index - 1]]
      : null;
  final next = index < uids.length ? groups[uids[index]] : null;
  bool touched(String p) =>
      (prev != null && isUnder(prev, p)) || (next != null && isUnder(next, p));
  bool emptyOk(String p) {
    final par = groupParent(p);
    if (par == null) return index == uids.length;
    return touched(par) || (emptyGroups.contains(par) && emptyOk(par));
  }

  for (var n = groupDepth(group); n >= 1; n--) {
    final p = pathPrefix(group, n)!;
    if (touched(p) || (emptyGroups.contains(p) && emptyOk(p))) return p;
  }
  return null;
}

/// 빈 그룹 정리: 항목이 아래에 생긴 빈 그룹은 빼고, 부모가 (항목 그룹으로도 빈 그룹으로도) 없으면 부모를 채운다.
/// 순서는 [empties] 를 따르고 부모가 자식 앞에 온다. 4단 이상은 버린다.
List<String> normalizeEmptyGroups(
  Map<int, String> groups,
  Iterable<String> empties,
) {
  final real = {
    for (final g in groups.values)
      for (var n = 1; n <= groupDepth(g); n++) pathPrefix(g, n)!,
  };
  final out = <String>[];
  for (final e in empties) {
    if (real.contains(e) || groupDepth(e) > maxGroupDepth) continue;
    for (var n = 1; n <= groupDepth(e); n++) {
      final p = pathPrefix(e, n)!;
      if (!real.contains(p) && !out.contains(p)) out.add(p);
    }
  }
  return out;
}

/// 빈 그룹 경로의 앞부분 [from] 을 [to] 로 바꾼다(이름 바꾸기·옮기기 공용, 겹친 경로는 하나로).
List<String> moveEmpties(Iterable<String> empties, String from, String to) => {
  for (final e in empties)
    isUnder(e, from) ? '$to${e.substring(from.length)}' : e,
}.toList();

List<String> renameEmpties(Iterable<String> empties, String path, String leaf) {
  final parent = groupParent(path);
  return moveEmpties(empties, path, parent == null ? leaf : '$parent/$leaf');
}

/// 그룹 [path] 를 풀 때: 그 아래 빈 하위는 한 단계 올라오고 [path] 자신(빈 그룹이면)은 사라진다.
List<String> ungroupEmpties(Iterable<String> empties, String path) {
  final parent = groupParent(path);
  return {
    for (final e in empties)
      if (e != path)
        if (isUnder(e, path))
          parent == null
              ? e.substring(path.length + 1)
              : '$parent${e.substring(path.length)}'
        else
          e,
  }.toList();
}

/// 그룹 [path] 와 그 아래 빈 하위를 없앤다(그룹과 항목 삭제).
List<String> removeEmpties(Iterable<String> empties, String path) => [
  for (final e in empties)
    if (!isUnder(e, path)) e,
];

/// 빈 그룹 [path] 를 상위 [parent] (null = 맨 위) 아래로 옮긴다. 이름이 겹치면 (2). 답의 path = 새 경로.
({List<String> empties, String path}) moveEmptyGroup(
  Map<int, String> groups,
  List<String> empties,
  String path,
  String? parent,
) {
  final leaf = uniqueGroupName(
    groupLeaf(path),
    siblingGroupNames(groups, removeEmpties(empties, path), parent),
  );
  final np = parent == null ? leaf : '$parent/$leaf';
  return (empties: moveEmpties(empties, path, np), path: np);
}

/// 콘티 목록 항목 클릭의 고르기 규칙(순수 함수). [visible] = 지금 보이는 항목 uid(트리 표시 순서, 접힌 그룹 안 항목 제외).
/// Shift = [anchor] 부터 [uid] 까지 보이는 항목만(그룹 머리줄·접힌 항목은 범위에 안 든다. 앵커가 안 보이면 그 항목 하나),
/// Shift+toggle = 기존 선택에 범위 더하기, toggle(⌘/Ctrl) = 하나씩 추가·해제, 아무것도 아니면 그 하나만.
({Set<int> selected, int? anchor}) applyContiSelect({
  required List<int> visible,
  required Set<int> selected,
  required int? anchor,
  required int uid,
  required bool shift,
  required bool toggle,
}) {
  if (shift) {
    final a = anchor == null ? -1 : visible.indexOf(anchor);
    final b = visible.indexOf(uid);
    if (a >= 0 && b >= 0) {
      final range = visible.sublist(a < b ? a : b, (a < b ? b : a) + 1);
      return (selected: {if (toggle) ...selected, ...range}, anchor: anchor);
    }
  }
  if (toggle) {
    final next = {...selected};
    if (!next.remove(uid)) next.add(uid);
    return (selected: next, anchor: uid);
  }
  return (selected: {uid}, anchor: uid);
}
