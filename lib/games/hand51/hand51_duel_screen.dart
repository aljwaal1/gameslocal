import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/audio_feedback.dart';
import '../../core/network/local_network_core.dart';
import 'hand51_card_face.dart';
import 'hand51_duel.dart';
import 'hand51_lan_session.dart';

class Hand51DuelScreen extends StatefulWidget {
  const Hand51DuelScreen({super.key, required this.network});
  final LocalNetworkCore network;

  @override
  State<Hand51DuelScreen> createState() => _Hand51DuelScreenState();
}

class _Hand51DuelScreenState extends State<Hand51DuelScreen> {
  late final Hand51LanSession _session;
  late final StreamSubscription<Map<String, dynamic>> _updates;
  late final StreamSubscription<LocalNetworkState> _connection;
  final _selected = <int>{};
  Timer? _waitingTimer;
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    _session = Hand51LanSession(widget.network);
    var oldRevision = _session.view?['revision'];
    var oldRoundFinished = false;
    _updates = _session.updates.listen((v) {
      if (!mounted) return;
      final newer = oldRevision != v['revision'];
      if (newer) {
        if (!oldRoundFinished && v['roundFinished'] == true) {
          if (v['roundWinner'] == 'me') {
            GameFeedback.win(GameAudioTheme.cards);
          } else {
            GameFeedback.lose(GameAudioTheme.cards);
          }
        } else if (oldRevision != null) {
          GameFeedback.move(GameAudioTheme.cards);
        }
      }
      oldRevision = v['revision'];
      oldRoundFinished = v['roundFinished'] == true;
      _waitingTimer?.cancel();
      setState(() {
        _waiting = false;
        if (newer || v['turnMine'] != true) _selected.clear();
      });
    });
    _connection = widget.network.stateStream.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _waitingTimer?.cancel();
    unawaited(_updates.cancel());
    unawaited(_connection.cancel());
    _session.dispose();
    super.dispose();
  }

  void _play(Hand51Op op, {List<int> cards = const [], int? meld}) {
    final revision = _session.view?['revision'];
    if (revision is! int || _waiting || !_session.connected) return;
    setState(() => _waiting = true);
    if (!_session.play(Hand51Command(op, revision, cards: cards, meld: meld))) {
      setState(() => _waiting = false);
      return;
    }
    _waitingTimer?.cancel();
    _waitingTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      setState(() => _waiting = false);
      _session.sync();
    });
  }

  Widget _card(int id, {bool active = false}) {
    final c = Hand51Card(id), selected = _selected.contains(id) && active;
    final face = Hand51CardFace(
        rank: c.label,
        suit: c.suit,
        joker: c.joker,
        picked: selected,
        compact: true);
    if (!active) return face;
    return Semantics(
      key: ValueKey('hand51-duel-card-$id'),
      button: true,
      selected: selected,
      label: c.joker ? 'جوكر' : '${c.label} ${c.suit}',
      child: InkWell(
        onTap: () => setState(() {
          if (!_selected.add(id)) _selected.remove(id);
        }),
        borderRadius: BorderRadius.circular(8),
        child: face,
      ),
    );
  }

  List<int> _ids(Object? raw) => raw is List
      ? raw
          .whereType<int>()
          .where((id) => id >= 0 && id < 54)
          .toList(growable: false)
      : const [];
  List<List<int>> _groups(Object? raw) => raw is List
      ? raw.whereType<List>().map(_ids).toList(growable: false)
      : const [];

  String _status(Map<String, dynamic> v) {
    if (!_session.connected)
      return 'انقطع اتصال اللاعب الآخر. انتظر عودته أو ارجع إلى الغرفة.';
    if (v['notice'] case final String notice) return notice;
    if (v['matchFinished'] == true) {
      return switch (v['matchWinner']) {
        'me' => 'فزت بالمباراة!',
        'tie' => 'تعادل في المباراة',
        _ => 'فاز اللاعب الآخر بالمباراة',
      };
    }
    if (v['roundFinished'] == true)
      return v['roundWinner'] == 'me'
          ? 'فزت بالجولة'
          : 'فاز اللاعب الآخر بالجولة';
    if (_waiting) return 'جارٍ تنفيذ الحركة…';
    if (v['turnMine'] != true) return 'دور اللاعب الآخر';
    return v['drew'] == true
        ? 'اختر مجموعة، أو ورقة واحدة للرمي'
        : 'دورك: اسحب من الرزمة أو المكشوفة';
  }

  @override
  Widget build(BuildContext context) {
    final v = _session.view;
    return Scaffold(
      backgroundColor: const Color(0xFF102A22),
      appBar: AppBar(
        title: const Text('Hand 51 · الشبكة المحلية'),
        centerTitle: false,
      ),
      body: v == null
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(18),
                child: Text('بانتظار توزيع الأوراق من المضيف…',
                    style: TextStyle(color: Colors.white)),
              ),
            )
          : _body(v),
    );
  }

  Widget _body(Map<String, dynamic> v) {
    final turn = _session.connected && v['turnMine'] == true && !_waiting;
    final canPlay = turn && v['drew'] == true;
    final draw = turn && v['drew'] != true;
    final hand = _ids(v['hand']),
        melds = _groups(v['melds']),
        opening = _groups(v['opening']);
    final discard = v['discard'], points = v['openingPoints'] as int? ?? 0;
    final chosen = _selected.toList();
    final ended = v['roundFinished'] == true;
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        children: [
          Text('الجولة ${v['round']} من 3 · الأقل مجموعًا يفوز',
              style: const TextStyle(
                  fontWeight: FontWeight.bold, color: Colors.white)),
          Text(
              'نقاطك ${v['ownPenalty']}  |  منافسك ${v['opponentPenalty']}  ·  أوراقه ${v['opponentCount']}',
              style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 8),
          Semantics(
              liveRegion: true,
              child: Text(_status(v),
                  key: const ValueKey('hand51-duel-status'),
                  style: const TextStyle(
                      color: Color(0xFFFFD166), fontWeight: FontWeight.bold))),
          const SizedBox(height: 12),
          if (!ended)
            Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    onPressed: draw && (v['stockCount'] as int) > 0
                        ? () => _play(Hand51Op.drawDeck)
                        : null,
                    child: Text('اسحب من الرزمة (${v['stockCount']})'),
                  ),
                  FilledButton.tonal(
                    onPressed: draw && discard is int
                        ? () => _play(Hand51Op.drawDiscard)
                        : null,
                    child: const Text('خذ المكشوفة'),
                  ),
                  if (discard is int) _card(discard),
                ]),
          const SizedBox(height: 10),
          const Text('أوراقك',
              style:
                  TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [for (final id in hand) _card(id, active: canPlay)]),
          if (canPlay)
            Wrap(spacing: 8, runSpacing: 6, children: [
              FilledButton(
                onPressed: chosen.length >= 3
                    ? () => _play(Hand51Op.meld, cards: chosen)
                    : null,
                child: Text(
                    v['opened'] == true ? 'أنزل المجموعة' : 'أضف مجموعة للفتح'),
              ),
              FilledButton.tonal(
                onPressed: chosen.length == 1 && opening.isEmpty
                    ? () => _play(Hand51Op.discard, cards: chosen)
                    : null,
                child: const Text('ارمِ المحددة'),
              ),
            ]),
          if (opening.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('فتح خاص: $points / 51',
                style: const TextStyle(color: Colors.white)),
            for (final group in opening)
              Wrap(
                  spacing: 3,
                  runSpacing: 3,
                  children: group.map((id) => _card(id)).toList()),
            Wrap(spacing: 8, children: [
              FilledButton(
                  onPressed: canPlay && points >= 51
                      ? () => _play(Hand51Op.confirm)
                      : null,
                  child: const Text('تأكيد الفتح')),
              FilledButton.tonal(
                  onPressed: canPlay ? () => _play(Hand51Op.cancel) : null,
                  child: const Text('إلغاء الفتح')),
            ]),
          ],
          if (melds.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('المجموعات على الطاولة',
                style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold)),
            for (var i = 0; i < melds.length; i++)
              Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Wrap(spacing: 4, runSpacing: 4, children: [
                    for (final id in melds[i]) _card(id),
                    if (canPlay && v['opened'] == true && chosen.length == 1)
                      FilledButton.tonal(
                          onPressed: () =>
                              _play(Hand51Op.extend, cards: chosen, meld: i),
                          child: Text('ركّب على المجموعة ${i + 1}')),
                  ])),
          ],
          if (ended)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _session.host
                  ? FilledButton(
                      onPressed: _session.connected && !_waiting
                          ? () => _play(v['matchFinished'] == true
                              ? Hand51Op.restart
                              : Hand51Op.next)
                          : null,
                      child: Text(v['matchFinished'] == true
                          ? 'مباراة جديدة'
                          : 'الجولة التالية'))
                  : const Text('المضيف يبدأ الجولة أو المباراة التالية.',
                      style: TextStyle(color: Colors.white70)),
            ),
        ],
      ),
    );
  }
}
