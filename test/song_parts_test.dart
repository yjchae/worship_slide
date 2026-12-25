import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/domain/conti_tree.dart';

/// 곡 묶음(나뉜 곡을 한 곡으로 보기) 순수 함수: 구간·행·번호·놓을 자리·이동 불변식·묶기·풀기.
void main() {
  // 1 | [2 3 4] | 5 (2~4 가 한 곡)
  ContiLayout song({
    Map<int, String> groups = const {},
    Set<int> noSpacer = const {},
  }) => ContiLayout(
    [1, 2, 3, 4, 5],
    Map.of(groups),
    Set.of(noSpacer),
    {2: 2, 3: 2, 4: 2},
  );
  List<List<int>> songsOf(ContiLayout l) => [for (final s in l.songs) s.uids];
  List<ContiRow> rowsOf(
    ContiLayout l, {
    Set<int> expanded = const {},
    Set<String> collapsed = const {},
  }) => contiRows(
    l.uids,
    l.groups,
    collapsed: collapsed,
    songParts: l.songParts,
    expandedSongs: expanded,
  );

  test('구간: 이어지고 번호·그룹이 같은 2개 이상만', () {
    expect(songsOf(song()), [
      [2, 3, 4],
    ]);
    expect(songRuns([1, 2, 3], {}, {1: 1, 3: 1}), isEmpty); // 떨어짐
    expect(songRuns([1, 2], {}, {1: 1}), isEmpty); // 하나뿐
    expect(songRuns([1, 2, 3], {3: 'a'}, {1: 1, 2: 1, 3: 1}).single.uids, [
      1,
      2,
    ]); // 그룹에서 끊김
    // 같은 번호가 두 구간이면 별개 묶음.
    expect(
      songRuns(
        [1, 2, 3, 4, 5],
        {},
        {1: 1, 2: 1, 4: 1, 5: 1},
      ).map((r) => r.uids),
      [
        [1, 2],
        [4, 5],
      ],
    );
  });

  test('사이 판정: 곡 안이면 번호, 맨 앞·맨 끝·목록 끝은 null', () {
    final l = song();
    expect(
      [
        for (var i = 0; i <= 5; i++)
          songPartBetween(l.uids, l.groups, l.songParts, i),
      ],
      [null, null, 2, 2, null, null],
    );
  });

  test('행: 접힌 한 줄·펼친 조각, 번호와 개수는 묶음을 1로', () {
    final l = song(groups: {2: 'a', 3: 'a', 4: 'a', 5: 'a'});
    final rows = rowsOf(l);
    expect(rows, hasLength(4)); // 1, 머리 a, 곡, 5
    final header = rows[1] as ContiHeaderRow;
    expect((header.count, header.unitCount, header.number), (4, 2, 2));
    final row = rows[2] as ContiSongRow;
    expect((row.uid, row.number, row.expanded, row.depth), (2, 2, false, 1));
    expect(row.song!.uids, [2, 3, 4]);
    expect((rows[3] as ContiItemRow).number, 3);

    final open = rowsOf(l, expanded: {2});
    expect(open, hasLength(7));
    expect(
      [for (final r in open.skip(3)) (r as ContiItemRow).uid],
      [2, 3, 4, 5],
    );
    expect((open[3] as ContiItemRow).song, isNotNull);
    expect((open.last as ContiItemRow).number, 3);
    expect(contiNumbers(l.uids, l.groups, l.songParts), [1, 2, 2, 2, 3]);
    expect(contiNumbers([], {}, {}), isEmpty);
  });

  test('놓을 자리: 접힌 줄은 곡 앞/뒤, 펼친 줄은 앞, 조각 사이는 곡 안', () {
    final l = song();
    int at(List<ContiRow> rows, int i, bool after) =>
        resolveDrop(rows, i, after, 5).index;
    final shut = rowsOf(l);
    expect((at(shut, 1, false), at(shut, 1, true)), (1, 4));
    final open = rowsOf(l, expanded: {2}); // 1, 곡, 2, 3, 4, 5
    expect((at(open, 1, false), at(open, 1, true)), (1, 1));
    expect((at(open, 2, false), at(open, 2, true)), (1, 2));
    expect((at(open, 4, false), at(open, 4, true)), (3, 4));
  });

  test('항목 옮기기: 곡 안이면 들고, 맨 앞·맨 끝이면 안 들고, 나온 조각은 돌아오면 다시 한 곡', () {
    final l = song();
    ContiSpot to(int i) => (index: i, group: null);
    expect(songsOf(moveItemTo(l, 5, to(2))), [
      [2, 5, 3, 4],
    ]);
    expect(songsOf(moveItemTo(l, 5, to(1))), [
      [2, 3, 4],
    ]);
    expect(songsOf(moveItemTo(l, 1, to(4))), [
      [2, 3, 4],
    ]);
    // 자기 곡 맨 끝으로 = 순서만 바뀜.
    expect(songsOf(moveItemTo(l, 2, to(4))), [
      [3, 4, 2],
    ]);
    // 가운데 조각이 나가도 남은 것은 한 곡, 바로 옆으로 돌아오면 다시 셋.
    final out = moveItemTo(l, 3, to(5));
    expect(out.uids, [1, 2, 4, 5, 3]);
    expect(songsOf(out), [
      [2, 4],
    ]);
    expect(songsOf(moveItemTo(out, 3, to(3))), [
      [2, 4, 3],
    ]);
    // 다른 항목과 함께 옮긴 조각이 자기 곡에 닿으면 사이에 낀 항목도 그 곡이다.
    expect(songsOf(moveItemsTo(l, [1, 3], to(3))), [
      [2, 1, 3, 4],
    ]);
  });

  test('고른 블록 안쪽에 놓아도 항목을 잃지 않고 순서를 지킨다', () {
    final l = ContiLayout([1, 2, 3, 4, 5, 6, 7], {}, {});
    for (var i = 0; i <= 7; i++) {
      final r = moveItemsTo(l, [1, 3, 5, 6, 7], (index: i, group: null));
      expect(r.uids.toSet(), hasLength(7), reason: '$i');
      expect(r.uids.where((u) => u.isOdd || u == 6), [1, 3, 5, 6, 7]);
    }
  });

  test('묶음 전체 옮기기: 다른 묶음 안이면 흡수, 여백 없음 표시 유지', () {
    final l = ContiLayout([1, 2, 3, 4], {}, {1, 3}, {1: 1, 2: 1, 3: 3, 4: 3});
    final r = moveItemsTo(l, [1, 2], (index: 3, group: null));
    expect(r.uids, [3, 1, 2, 4]);
    expect(songsOf(r), [
      [3, 1, 2, 4],
    ]);
    expect(r.noSpacer, contains(1));
    // 놓인 곡이 목록에서 더 앞에 있어도 흡수된다.
    expect(songsOf(moveItemsTo(l, [3, 4], (index: 1, group: null))), [
      [1, 3, 4, 2],
    ]);
    final end = moveItemsTo(l, [1, 2], (index: 4, group: null));
    expect(songsOf(end), [
      [3, 4],
      [1, 2],
    ]);
  });

  test('그룹: 곡 가운데로 안 들어가고, 한 칸은 곡을 통째로 건너뛴다', () {
    final l = ContiLayout([1, 2, 3, 4], {1: 'g'}, {}, {2: 2, 3: 2, 4: 2});
    final run = groupRuns(l.uids, l.groups).single;
    expect(groupStepIndex(l, run, 1), 4);
    final back = moveGroupTo(l, run, 4);
    expect(songsOf(back), [
      [2, 3, 4],
    ]);
    expect(
      groupStepIndex(back, groupRuns(back.uids, back.groups).single, -1),
      0,
    );
    int? at(List<ContiRow> rows, int i, ContiDropZone z) =>
        resolveGroupDrop(rows, i, z, run, l.uids, l.groups).spot?.index;
    // 머리 g, 1, 곡, 2, 3, 4
    final open = rowsOf(l, expanded: {2});
    expect(at(open, 2, ContiDropZone.after), isNull); // 곡 앞 = 제자리
    expect(at(open, 3, ContiDropZone.before), isNull);
    expect(at(open, 3, ContiDropZone.after), 4);
    expect(at(open, 4, ContiDropZone.before), 4);
    expect(at(rowsOf(l), 2, ContiDropZone.after), 4);
  });

  test('그룹 만들기: 조각 하나만 골라도 곡 전체가 든다', () {
    final l = createGroupWithItems(song(), [3], 'g');
    expect(l.uids, [1, 2, 3, 4, 5]);
    expect(l.groups, {2: 'g', 3: 'g', 4: 'g'});
    expect(songsOf(l), [
      [2, 3, 4],
    ]);
    final sub = createSubGroupWithItems(l, groupRuns(l.uids, l.groups).single, [
      4,
    ], 's');
    expect(sub.groups, {2: 'g/s', 3: 'g/s', 4: 'g/s'});
  });

  test('묶기 가능 여부: 이유 순서', () {
    final l = song(groups: {1: 'a'});
    bool isSong(int u) => u != 1 && u != 5;
    SongBindReject? why(Set<int> s, [Set<int> open = const {}]) =>
        songBindReject(l, s, isSong, expandedSongs: open);
    expect(why({}), SongBindReject.tooFew);
    expect(why({5}), SongBindReject.tooFew);
    expect(why({99, 5}), SongBindReject.tooFew); // 이미 지워진 항목은 안 센다
    expect(why({2, 3, 4}), SongBindReject.tooFew); // 접힌 곡 줄 하나
    expect(why({2, 3}, {2}), SongBindReject.alreadyOne);
    expect(why({1, 5}), SongBindReject.notAdjacent);
    expect(why({1, 2}), SongBindReject.differentGroup);
    expect(why({4, 5}), isNull); // 조각 하나만 걸쳐도 묶음 통째로
    expect(
      songBindReject(ContiLayout([1, 5], {}, {}), {1, 5}, isSong),
      SongBindReject.noSong,
    );
  });

  test('묶기·풀기: 번호만 바뀌고, 떨어져 나간 조각과 번호가 안 겹친다', () {
    final l = song(noSpacer: {2, 4});
    final bound = bindSongs(l, {4, 5});
    expect(songsOf(bound), [
      [2, 3, 4, 5],
    ]);
    expect(bound.uids, l.uids);
    expect(bound.noSpacer, l.noSpacer);
    final free = unbindSong(bound, bound.songs.single);
    expect(free.songParts, isEmpty);
    expect(free.uids, l.uids);

    // 2 를 떼어 1 과 묶은 뒤 원래 곡 옆에 놓아도 두 곡이다.
    final out = moveItemTo(l, 2, (index: 0, group: null)); // 2 1 3 4 5
    expect(songsOf(bindSongs(out, {2, 1})), [
      [2, 1],
      [3, 4],
    ]);
  });

  test('아무렇게나 옮겨도 곡은 갈라지지 않는다(불변식)', () {
    final rnd = Random(11);
    for (var round = 0; round < 300; round++) {
      var l = ContiLayout(
        List.generate(14, (i) => i + 1),
        {4: 'a', 5: 'a', 6: 'a', 7: 'a', 10: 'b', 11: 'b/c', 12: 'b/c'},
        {2},
        {1: 1, 2: 1, 3: 1, 5: 5, 6: 5, 11: 11, 12: 11},
      );
      for (var n = 0; n < 60; n++) {
        final before = l;
        final expanded = {
          for (final s in l.songs)
            if (rnd.nextBool()) s.part,
        };
        final rows = rowsOf(l, expanded: expanded);
        final i = rnd.nextInt(rows.length);
        final after = rnd.nextBool();
        final Set<int> moved;
        if (rnd.nextInt(4) == 0) {
          final runs = allGroupRuns(l.uids, l.groups);
          if (runs.isEmpty) continue;
          final run = runs[rnd.nextInt(runs.length)];
          moved = l.uids.sublist(run.start, run.end).toSet();
          final spot = resolveGroupDrop(
            rows,
            i,
            ContiDropZone.values[rnd.nextInt(3)],
            run,
            l.uids,
            l.groups,
          ).spot;
          final step = groupStepIndex(l, run, after ? 1 : -1);
          if (spot != null) {
            l = moveGroupTo(
              l,
              run,
              spot.index,
              setParent: true,
              parent: spot.group,
            );
          } else if (step != null) {
            l = moveGroupTo(l, run, step);
          }
        } else {
          final picked = {
            for (var k = 0; k <= rnd.nextInt(3); k++)
              l.uids[rnd.nextInt(l.uids.length)],
          };
          // 절반은 곡 줄째, 절반은 조각만.
          moved = rnd.nextBool() ? withWholeSongs(l, picked) : picked;
          l = moveItemsTo(l, moved, resolveDrop(rows, i, after, 14));
        }
        final why = 'round $round step $n: ${before.uids} → ${l.uids}';
        expect(l.uids.toSet(), hasLength(14), reason: why);
        for (final s in before.songs) {
          // 통째로 옮겼거나 안 옮긴 조각들은 계속 한 묶음 안이다.
          final whole = moved.containsAll(s.uids);
          final keep = {
            for (final u in s.uids)
              if (whole || !moved.contains(u)) u,
          };
          if (keep.length < 2) continue;
          expect(
            l.songs.where((r) => r.uids.toSet().containsAll(keep)),
            hasLength(1),
            reason: '$why, 곡 ${s.uids}',
          );
        }
        // 접힌 행 수 = 화면 개수, 번호는 1부터 하나씩.
        final numbers = [
          for (final r in rowsOf(l))
            if (r is ContiItemRow) r.number,
        ];
        expect(numbers, List.generate(numbers.length, (k) => k + 1));
        expect(
          numbers.length,
          contiNumbers(l.uids, l.groups, l.songParts).last,
        );
      }
    }
  });
}
