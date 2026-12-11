import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../design/app_theme.dart';
import 'app_settings.dart';
import 'game_definition.dart';
import 'game_help.dart';
import 'network/arcade_browser_games.dart';
import 'network/arcade_browser_room.dart';
import 'network/local_network_core.dart';
import 'network/local_room_discovery.dart';
import 'network/local_wifi_transport.dart';
import 'network/network_message.dart';

class GameRoomScreen extends StatefulWidget {
  const GameRoomScreen({super.key, required this.game});
  final GameDefinition game;

  @override
  State<GameRoomScreen> createState() => _GameRoomScreenState();
}

class _GameRoomScreenState extends State<GameRoomScreen> {
  late final LocalNetworkCore networkCore;
  final LocalRoomDiscovery _discovery = LocalRoomDiscovery();
  StreamSubscription<NetworkMessage>? _subscription;
  StreamSubscription<LocalNetworkState>? _stateSubscription;
  final TextEditingController _hostController = TextEditingController();
  final TextEditingController _internetRoomController = TextEditingController();
  final TextEditingController _playerNameController = TextEditingController();
  bool _isHost = true;
  NetworkConnectionKind _connectionKind = NetworkConnectionKind.local;
  bool _opened = false;
  bool _searching = false;
  bool _joining = false;
  bool _preparingBrowser = false;
  ArcadeBrowserRoom? _browserRoom;
  Uri? _browserUrl;
  List<DiscoveredRoom> _rooms = const <DiscoveredRoom>[];

  bool get _isNameGame => widget.game.id == 'name_animal_object';

  bool get _supportsRobot => widget.game.capabilities.robot;

  String get _availableModesText {
    final capabilities = widget.game.capabilities;
    final modes = <String>[
      if (capabilities.robot) 'ضد الروبوت',
      if (capabilities.solo) 'فردي',
      if (capabilities.sameDevice) 'على هذا الجهاز',
      if (capabilities.lan) 'عبر الشبكة المحلية',
      if (capabilities.internet) 'عبر الإنترنت',
    ];
    return modes.isEmpty
        ? 'راجع تعليمات اللعبة قبل البدء.'
        : 'متاح: ${modes.join('، ')}.';
  }

  String get _offlineModeText {
    if (widget.game.capabilities.solo) {
      return 'العب بمفردك دون اتصال أو إنشاء غرفة.';
    }
    if (widget.game.capabilities.robot && widget.game.capabilities.sameDevice) {
      return 'اختر اللعب ضد الروبوت أو مشاركة الجهاز مع صديق.';
    }
    if (widget.game.capabilities.robot) {
      return 'ابدأ مواجهة مباشرة ضد الروبوت بالمستوى الذي تختاره.';
    }
    if (widget.game.capabilities.sameDevice) {
      return 'ابدأ اللعب مباشرة على هذا الجهاز دون إنشاء غرفة.';
    }
    return 'ابدأ اللعب مباشرة دون إنشاء غرفة أو اتصال.';
  }

  bool get _supportsBrowserQr => widget.game.capabilities.browser;

  ArcadeBrowserGame? get _arcadeBrowserGame =>
      _supportsBrowserQr ? arcadeBrowserGameFor(widget.game.id) : null;

  bool get _usesInGameBrowserQr =>
      _supportsBrowserQr && _arcadeBrowserGame == null;

  Color get _accent {
    switch (widget.game.id) {
      case 'football_penalties':
      case 'champions_penalties':
        return const Color(0xFF0EA5E9);
      case 'xo':
        return const Color(0xFF7C3AED);
      case 'checkers':
        return const Color(0xFFE11D48);
      case 'domino':
        return const Color(0xFF0F766E);
      case 'cards':
        return const Color(0xFFF59E0B);
      case 'name_animal_object':
        return const Color(0xFF8B5CF6);
      case 'sheikh_beard':
        return const Color(0xFF2563EB);
      case 'dots_boxes':
        return const Color(0xFF14B8A6);
      default:
        return AppColors.primary;
    }
  }

  @override
  void initState() {
    super.initState();
    if (!widget.game.capabilities.lan && widget.game.capabilities.internet) {
      _connectionKind = NetworkConnectionKind.internet;
    }
    _playerNameController.text = AppSettingsController.instance.playerName;
    networkCore = LocalNetworkCore(
      gameId: widget.game.id,
      maxLocalPlayers: _arcadeBrowserGame == null ? 12 : 2,
    );
    _subscription = networkCore.messages.listen((NetworkMessage message) {
      if (message.type == NetworkMessageType.startGame && !_opened) {
        _openGame(useNetwork: true);
      }
    });
    _stateSubscription = networkCore.stateStream.listen((
      LocalNetworkState state,
    ) {
      if (state.mode == LocalNetworkMode.host &&
          state.connectionKind == NetworkConnectionKind.local &&
          (state.status == LocalNetworkStatus.ready ||
              state.status == LocalNetworkStatus.connected) &&
          state.hostAddress.isNotEmpty) {
        unawaited(_startAdvertisingSafely(state));
      } else if (state.mode != LocalNetworkMode.host) {
        unawaited(_discovery.stopAdvertising());
      }
    });
  }

  Future<void> _startAdvertisingSafely(LocalNetworkState state) async {
    final List<String> inviterNames = state.players
        .where((LocalPlayer player) => player.isHost)
        .map((LocalPlayer player) => player.name)
        .toList(growable: false);
    final String inviterName =
        inviterNames.isEmpty ? 'لاعب' : inviterNames.first;
    try {
      await _discovery.startAdvertising(
        gameId: widget.game.id,
        host: state.hostAddress,
        port: state.port,
        roomCode: state.roomCode,
        name: '${widget.game.name} • $inviterName • ${state.roomCode}',
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _stateSubscription?.cancel();
    _hostController.dispose();
    _internetRoomController.dispose();
    _playerNameController.dispose();
    unawaited(_discovery.dispose());
    unawaited(_closeBrowserRoom());
    networkCore.dispose();
    super.dispose();
  }

  void _openGame({required bool useNetwork}) {
    if (_opened) return;
    _opened = true;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (BuildContext context) =>
            widget.game.builder(context, useNetwork ? networkCore : null),
      ),
    ).then((_) async {
      _opened = false;
      final finishedHand51Duel = useNetwork && widget.game.id == 'hand51';
      if (!mounted || (_browserRoom == null && !finishedHand51Duel)) return;
      await _closeBrowserRoom();
      if (mounted) await networkCore.reset(connectionKind: _connectionKind);
    });
  }

  void _start() {
    final LocalNetworkState state = networkCore.state;
    if (state.mode == LocalNetworkMode.host &&
        (state.status == LocalNetworkStatus.ready ||
            state.status == LocalNetworkStatus.connected)) {
      final isBrowserArcade = _arcadeBrowserGame != null &&
          state.connectionKind == NetworkConnectionKind.local;
      if (isBrowserArcade && !state.players.any((p) => !p.isHost && p.isReady))
        return;
      networkCore.startGame();
    } else if (!_isNameGame && state.mode == LocalNetworkMode.idle) {
      _openGame(useNetwork: false);
    }
  }

  Future<void> _closeBrowserRoom() async {
    final room = _browserRoom;
    _browserRoom = null;
    _browserUrl = null;
    await room?.close();
  }

  Future<void> _showBrowserInvitation() async {
    final spec = _arcadeBrowserGame;
    final active = networkCore.state;
    if (spec == null ||
        _preparingBrowser ||
        active.mode != LocalNetworkMode.host ||
        active.connectionKind != NetworkConnectionKind.local) return;
    var url = _browserUrl;
    if (url == null) {
      if (active.players.length >= 2) return;
      setState(() => _preparingBrowser = true);
      final room = ArcadeBrowserRoom(host: networkCore, game: spec);
      _browserRoom = room;
      try {
        url = await room.start();
        if (!mounted || !identical(room, _browserRoom)) return;
        _browserUrl = url;
      } on Object {
        if (identical(room, _browserRoom)) await _closeBrowserRoom();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('تعذّر إنشاء الدعوة. تأكد من اتصال أندرويد بالـWi-Fi.'),
          ));
        }
        return;
      } finally {
        if (mounted) setState(() => _preparingBrowser = false);
      }
    }
    final invite = url.toString();
    final invitationRoom = _browserRoom;
    if (!mounted || invitationRoom == null) return;
    final start = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StreamBuilder<LocalNetworkState>(
        stream: networkCore.stateStream,
        initialData: networkCore.state,
        builder: (context, snapshot) {
          final players = snapshot.data?.players ?? const <LocalPlayer>[];
          final connected =
              players.any((player) => !player.isHost && player.isReady);
          return AlertDialog(
            scrollable: true,
            title: const Text('دعوة لاعب من الآيفون'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                    'وصّل الجهازين على نفس شبكة الواي فاي أو نقطة الاتصال. '
                    'امسح الرمز بكاميرا الآيفون وافتح الرابط في سفاري، ثم اكتب اسمك وانضم.'),
                const SizedBox(height: 12),
                Semantics(
                  label: 'رمز دعوة غرفة اللعب',
                  child: QrImageView(
                    data: invite,
                    size: 186,
                    backgroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 10),
                if (connected)
                  const Text('انضم لاعب. الغرفة جاهزة.')
                else
                  StreamBuilder<bool>(
                    stream: invitationRoom.pageRequests,
                    initialData: invitationRoom.pageRequested,
                    builder: (context, page) => Text(page.data == true
                        ? 'وصل طلب صفحة الدعوة. اضغط «انضم إلى الغرفة» على الآيفون.'
                        : 'لم يصل طلب الصفحة بعد. إذا غيّرت الشبكة، ارجع وأعد فتح الدعوة. '
                            'إذا كان VPN الشخصي مفعّلًا، اسمح باتصالات الشبكة المحلية في إعداداته.'),
                  ),
                TextButton.icon(
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: invite)),
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: const Text('نسخ الرابط'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('رجوع'),
              ),
              FilledButton(
                onPressed:
                    connected ? () => Navigator.pop(dialogContext, true) : null,
                child: const Text('بدء المباراة'),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || !identical(invitationRoom, _browserRoom)) return;
    if (start == true && networkCore.state.players.length >= 2) {
      _start();
    } else if (networkCore.state.players.every((player) => player.isHost)) {
      // Dismissed before a player joined: discard the old listener and URL.
      await _closeBrowserRoom();
      if (mounted) setState(() {});
    }
  }

  Future<void> _changeMode(bool host) async {
    if (_isHost == host) return;
    await _closeBrowserRoom();
    if (networkCore.state.mode != LocalNetworkMode.idle) {
      await networkCore.reset(connectionKind: _connectionKind);
    }
    await _discovery.stopAdvertising();
    if (!mounted) return;
    setState(() {
      _isHost = host;
      _rooms = const <DiscoveredRoom>[];
      _searching = false;
      _joining = false;
    });
  }

  Future<void> _changeConnectionKind(NetworkConnectionKind kind) async {
    if (_connectionKind == kind) return;
    await _closeBrowserRoom();
    if (networkCore.state.mode != LocalNetworkMode.idle) {
      await networkCore.reset(connectionKind: kind);
    }
    await _discovery.stopAdvertising();
    if (!mounted) return;
    setState(() {
      _connectionKind = kind;
      _rooms = const <DiscoveredRoom>[];
      _searching = false;
      _joining = false;
    });
  }

  Future<void> _findRooms() async {
    if (_searching || _joining) return;
    setState(() {
      _searching = true;
      _rooms = const <DiscoveredRoom>[];
    });

    List<DiscoveredRoom> rooms = const <DiscoveredRoom>[];
    try {
      rooms = await _discovery.discover(gameId: widget.game.id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'تعذر البحث التلقائي. تأكد من اتصال الجهازين بنفس Wi-Fi أو استخدم الاتصال اليدوي.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _searching = false;
          _rooms = rooms;
        });
      }
    }

    if (mounted && rooms.length == 1) {
      await _joinDiscoveredRoom(rooms.first);
    }
  }

  Future<void> _joinDiscoveredRoom(DiscoveredRoom room) async {
    if (_joining) return;
    if (!_savePlayerName()) return;
    setState(() => _joining = true);
    try {
      if (networkCore.state.mode == LocalNetworkMode.host) {
        networkCore.disconnect();
        await _discovery.stopAdvertising();
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      await networkCore.joinRoom(
        hostAddress: room.host,
        playerName: _playerNameController.text,
        port: room.port,
        roomCode: room.roomCode,
      );
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  bool _savePlayerName() {
    final String name = _playerNameController.text.trim();
    if (name.isNotEmpty) {
      AppSettingsController.instance.setPlayerName(name);
      return true;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('اكتب اسمك أولًا ليظهر للاعبين.')),
    );
    return false;
  }

  Future<void> _createRoom() async {
    if (!_savePlayerName()) return;
    if (_connectionKind == NetworkConnectionKind.internet) {
      await networkCore.createInternetRoom(
        playerName: _playerNameController.text,
      );
    } else {
      await networkCore.createRoom(playerName: _playerNameController.text);
    }
  }

  Future<void> _retryConnection(LocalNetworkState state) async {
    if (_joining || !_savePlayerName()) return;
    setState(() => _joining = true);
    try {
      if (state.mode == LocalNetworkMode.host) {
        await _closeBrowserRoom();
        if (state.connectionKind == NetworkConnectionKind.internet) {
          await networkCore.createInternetRoom(
            playerName: _playerNameController.text,
          );
        } else {
          await networkCore.createRoom(playerName: _playerNameController.text);
        }
      } else {
        await networkCore.reconnect();
      }
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  Widget _modeButton({
    required bool selected,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: <Color>[_accent, _accent.withOpacity(.72)],
                  )
                : null,
            color: selected ? null : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? _accent : const Color(0x1F0F172A),
              width: selected ? 2 : 1,
            ),
            boxShadow: selected
                ? <BoxShadow>[
                    BoxShadow(
                      color: _accent.withOpacity(.24),
                      blurRadius: 16,
                      offset: const Offset(0, 7),
                    ),
                  ]
                : const <BoxShadow>[],
          ),
          child: Column(
            children: <Widget>[
              Icon(icon, color: selected ? Colors.white : _accent, size: 30),
              const SizedBox(height: 7),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: selected ? Colors.white : AppColors.ink,
                  fontWeight: FontWeight.w900,
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: selected ? Colors.white70 : AppColors.muted,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _offlineLaunchCard() {
    final settings = AppSettingsController.instance;
    final selected = settings.botDifficultyFor(widget.game.id);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: <Color>[_accent.withOpacity(.15), const Color(0xFFF8FAFC)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: _accent.withOpacity(.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: _accent,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(
                  widget.game.capabilities.solo
                      ? Icons.person_rounded
                      : Icons.smart_toy_rounded,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      switch (widget.game.capabilities) {
                        GameCapabilities(solo: true) => 'لعب فردي',
                        GameCapabilities(robot: true, sameDevice: true) =>
                          'ضد الروبوت / على الجهاز',
                        GameCapabilities(robot: true) => 'ضد الروبوت',
                        _ => 'على هذا الجهاز',
                      },
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _offlineModeText,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 11,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_supportsRobot) ...<Widget>[
            const SizedBox(height: 14),
            const Text(
              'مستوى الروبوت لهذه اللعبة',
              style: TextStyle(
                color: AppColors.inkSoft,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 7),
            SegmentedButton<BotDifficulty>(
              showSelectedIcon: false,
              segments: const <ButtonSegment<BotDifficulty>>[
                ButtonSegment<BotDifficulty>(
                  value: BotDifficulty.easy,
                  label: Text('سهل'),
                ),
                ButtonSegment<BotDifficulty>(
                  value: BotDifficulty.normal,
                  label: Text('متوسط'),
                ),
                ButtonSegment<BotDifficulty>(
                  value: BotDifficulty.hard,
                  label: Text('صعب'),
                ),
              ],
              selected: <BotDifficulty>{selected},
              onSelectionChanged: (values) {
                settings.setBotDifficultyFor(widget.game.id, values.first);
                setState(() {});
              },
            ),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 15),
              backgroundColor: _accent,
            ),
            onPressed: () => _openGame(useNetwork: false),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
              _supportsRobot
                  ? 'ابدأ الآن • ${settings.botDifficultyTextFor(widget.game.id)}'
                  : widget.game.capabilities.solo
                      ? 'ابدأ اللعب الفردي'
                      : 'ابدأ الآن',
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );
  }

  Widget _roomStatusCard(LocalNetworkState state, bool hostReady) {
    final bool active = state.status == LocalNetworkStatus.ready ||
        state.status == LocalNetworkStatus.connected;
    final bool interrupted = state.status == LocalNetworkStatus.disconnected ||
        state.status == LocalNetworkStatus.error;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: <Color>[
            const Color(0xFF071A26),
            Color.lerp(const Color(0xFF071A26), _accent, .34)!,
          ],
        ),
        borderRadius: BorderRadius.circular(26),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x2A0F172A),
            blurRadius: 20,
            offset: Offset(0, 9),
          ),
        ],
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(.10),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(
                  active
                      ? Icons.wifi_tethering_rounded
                      : Icons.link_off_rounded,
                  color: active ? const Color(0xFF5EEAD4) : Colors.white54,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      active
                          ? 'الغرفة جاهزة'
                          : interrupted
                              ? 'الاتصال متوقف'
                              : 'لم يتم إنشاء غرفة بعد',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      state.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: active
                      ? const Color(0x225EEAD4)
                      : const Color(0x18FFFFFF),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: active
                        ? const Color(0x665EEAD4)
                        : const Color(0x28FFFFFF),
                  ),
                ),
                child: Text(
                  active
                      ? 'متصل'
                      : interrupted
                          ? 'يحتاج إعادة اتصال'
                          : 'غير متصل',
                  style: TextStyle(
                    color: active ? const Color(0xFF99F6E4) : Colors.white60,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          if (state.roomCode.isNotEmpty) ...<Widget>[
            const SizedBox(height: 18),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 12),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(.09),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withOpacity(.12)),
              ),
              child: Column(
                children: <Widget>[
                  const Text(
                    'رمز الغرفة',
                    style: TextStyle(
                      color: Colors.white60,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    state.roomCode,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 34,
                      letterSpacing: 5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    state.connectionKind == NetworkConnectionKind.internet
                        ? 'شارك هذا الرمز؛ يمكن الانضمام من أي شبكة'
                        : _usesInGameBrowserQr
                            ? 'افتح QR الكبير وشاركه قبل ظهور لوحة اللعب'
                            : _arcadeBrowserGame != null
                                ? 'شارك دعوة Safari أو اختر الانضمام من تطبيق أندرويد'
                                : 'شارك الرمز مع اللاعب الموجود على نفس الشبكة',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white60, fontSize: 10),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: _roomMetric(
                  Icons.people_alt_rounded,
                  '${state.players.length}',
                  'متصلون',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _roomMetric(
                  hostReady
                      ? Icons.check_circle_rounded
                      : Icons.hourglass_top_rounded,
                  hostReady ? 'جاهز' : 'انتظار',
                  'الحالة',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _roomMetric(IconData icon, String value, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(.08),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(icon, color: const Color(0xFF99F6E4), size: 17),
          const SizedBox(width: 7),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 14,
                ),
              ),
              Text(
                label,
                style: const TextStyle(color: Colors.white54, fontSize: 9),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _playerStrip(LocalNetworkState state) {
    if (state.players.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0x140F172A)),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(Icons.person_add_alt_1_rounded, color: AppColors.muted),
            SizedBox(width: 8),
            Flexible(
              child: Text(
                'بانتظار انضمام لاعب',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.muted,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: <Widget>[
        for (final LocalPlayer player in state.players)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              color: player.isHost ? _accent.withOpacity(.10) : Colors.white,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: player.isHost
                    ? _accent.withOpacity(.38)
                    : const Color(0x180F172A),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                CircleAvatar(
                  radius: 11,
                  backgroundColor:
                      player.isHost ? _accent : const Color(0xFFE2E8F0),
                  child: Icon(
                    player.isHost ? Icons.star_rounded : Icons.person_rounded,
                    size: 13,
                    color: player.isHost ? Colors.white : AppColors.ink,
                  ),
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    player.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _joinPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        FilledButton.icon(
          onPressed: _searching || _joining ? null : _findRooms,
          icon: _searching || _joining
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.radar_rounded),
          label: Text(
            _joining
                ? 'جاري الدخول...'
                : _searching
                    ? 'جاري البحث على الشبكة...'
                    : 'البحث عن الغرف القريبة',
          ),
        ),
        if (_rooms.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          for (final DiscoveredRoom room in _rooms)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: _accent.withOpacity(.22)),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: _accent.withOpacity(.10),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(Icons.sports_esports_rounded, color: _accent),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          room.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                        Text(
                          'رمز ${room.roomCode}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    onPressed:
                        _joining ? null : () => _joinDiscoveredRoom(room),
                    child: const Text('دخول'),
                  ),
                ],
              ),
            ),
        ],
        if (_rooms.isEmpty && !_searching) ...<Widget>[
          const SizedBox(height: 8),
          ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 8),
            title: const Text(
              'اتصال يدوي',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: const Text('استخدمه فقط إذا لم تظهر الغرفة تلقائيًا'),
            childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
            children: <Widget>[
              TextField(
                controller: _hostController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'IP جهاز الداعي',
                  hintText: '192.168.1.8',
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _joining
                      ? null
                      : () async {
                          if (!_savePlayerName()) return;
                          setState(() => _joining = true);
                          try {
                            await networkCore.joinRoom(
                              hostAddress: _hostController.text,
                              playerName: _playerNameController.text,
                              port: LocalWifiTransport.defaultPort,
                            );
                          } finally {
                            if (mounted) setState(() => _joining = false);
                          }
                        },
                  icon: const Icon(Icons.link_rounded),
                  label: const Text('اتصال يدوي'),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _internetJoinPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: _internetRoomController,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          maxLength: 6,
          decoration: const InputDecoration(
            labelText: 'رمز غرفة الإنترنت',
            hintText: 'مثال: K7P4WX',
            prefixIcon: Icon(Icons.vpn_key_rounded),
            counterText: '',
          ),
          onSubmitted: (_) => unawaited(_joinInternetRoom()),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _joining ? null : _joinInternetRoom,
          icon: _joining
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.public_rounded),
          label: Text(_joining ? 'جاري الدخول...' : 'دخول غرفة الإنترنت'),
        ),
        const SizedBox(height: 8),
        const Text(
          'يمكن للداعي واللاعبين استخدام شبكات Wi-Fi أو بيانات هاتف مختلفة.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.muted, fontSize: 11),
        ),
      ],
    );
  }

  Future<void> _joinInternetRoom() async {
    if (_joining || !_savePlayerName()) return;
    setState(() => _joining = true);
    try {
      await networkCore.joinInternetRoom(
        roomCode: _internetRoomController.text,
        playerName: _playerNameController.text,
      );
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.game.name),
        actions: <Widget>[
          IconButton(
            tooltip: 'طريقة اللعب',
            onPressed: () => showGameHelp(context, widget.game),
            icon: const Icon(Icons.help_outline_rounded),
          ),
        ],
      ),
      body: StreamBuilder<LocalNetworkState>(
        stream: networkCore.stateStream,
        initialData: networkCore.state,
        builder:
            (BuildContext context, AsyncSnapshot<LocalNetworkState> snapshot) {
          final LocalNetworkState state =
              snapshot.data ?? LocalNetworkState.idle();
          final bool hostReady = state.mode == LocalNetworkMode.host &&
              (state.status == LocalNetworkStatus.ready ||
                  state.status == LocalNetworkStatus.connected);
          final bool canStart = hostReady &&
              (_usesInGameBrowserQr &&
                      state.connectionKind == NetworkConnectionKind.local
                  ? state.players.isNotEmpty
                  : state.players.any((p) => !p.isHost && p.isReady));
          final bool operationPending =
              state.status == LocalNetworkStatus.preparing || _joining;
          final bool canRetry =
              state.status == LocalNetworkStatus.disconnected ||
                  state.status == LocalNetworkStatus.error;

          return ListView(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 22),
            children: <Widget>[
              Container(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: <Color>[_accent.withOpacity(.15), Colors.white],
                  ),
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(color: _accent.withOpacity(.16)),
                ),
                child: Column(
                  children: <Widget>[
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: <Color>[
                            _accent,
                            _accent.withOpacity(.72),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(19),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: _accent.withOpacity(.24),
                            blurRadius: 15,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.groups_2_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'اختر طريقة اللعب',
                      style: TextStyle(
                        color: _accent,
                        fontSize: 11,
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      widget.game.name,
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontSize: 25,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _availableModesText,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              if (!_isNameGame &&
                  widget.game.capabilities.hasOfflineMode) ...<Widget>[
                const SizedBox(height: 12),
                _offlineLaunchCard(),
                if (widget.game.capabilities.hasNetworkMode) ...<Widget>[
                  const SizedBox(height: 18),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Divider(color: _accent.withOpacity(.22)),
                      ),
                      const Flexible(
                        flex: 8,
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            'أو العب مع أجهزة أخرى',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Divider(color: _accent.withOpacity(.22)),
                      ),
                    ],
                  ),
                ],
              ],
              if (widget.game.capabilities.hasNetworkMode) ...<Widget>[
                const SizedBox(height: 12),
                SegmentedButton<NetworkConnectionKind>(
                  showSelectedIcon: false,
                  segments: <ButtonSegment<NetworkConnectionKind>>[
                    if (widget.game.capabilities.lan)
                      const ButtonSegment<NetworkConnectionKind>(
                        value: NetworkConnectionKind.local,
                        icon: Icon(Icons.wifi_rounded),
                        label: Text('نفس الشبكة'),
                      ),
                    if (widget.game.capabilities.internet)
                      const ButtonSegment<NetworkConnectionKind>(
                        value: NetworkConnectionKind.internet,
                        icon: Icon(Icons.public_rounded),
                        label: Text('عبر الإنترنت'),
                      ),
                  ],
                  selected: <NetworkConnectionKind>{_connectionKind},
                  onSelectionChanged: operationPending
                      ? null
                      : (Set<NetworkConnectionKind> values) =>
                          unawaited(_changeConnectionKind(values.first)),
                ),
                const SizedBox(height: 8),
                Text(
                  _connectionKind == NetworkConnectionKind.internet
                      ? 'لا يشترط أن تكونوا على نفس الشبكة • الدخول برمز من 6 خانات'
                      : 'اتصال مباشر عبر Wi-Fi / Hotspot بدون إنترنت',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (widget.game.capabilities.hasNetworkMode) ...<Widget>[
                if (canRetry) ...<Widget>[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF7ED),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFFDBA74)),
                    ),
                    child: Row(
                      children: <Widget>[
                        const Icon(
                          Icons.wifi_off_rounded,
                          color: Color(0xFFC2410C),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            state.message,
                            style: const TextStyle(
                              color: Color(0xFF9A3412),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: _joining
                              ? null
                              : () => unawaited(_retryConnection(state)),
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('إعادة الاتصال'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _playerNameController,
                  enabled: state.mode == LocalNetworkMode.idle,
                  textInputAction: TextInputAction.done,
                  maxLength: 24,
                  decoration: const InputDecoration(
                    labelText: 'اسمك داخل الغرفة',
                    hintText: 'مثال: أحمد',
                    prefixIcon: Icon(Icons.badge_outlined),
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    _modeButton(
                      selected: _isHost,
                      icon: Icons.add_circle_outline_rounded,
                      title: 'إنشاء غرفة',
                      subtitle: 'اسمي يظهر للاعبين',
                      onTap: operationPending
                          ? null
                          : () => unawaited(_changeMode(true)),
                    ),
                    const SizedBox(width: 10),
                    _modeButton(
                      selected: !_isHost,
                      icon: Icons.travel_explore_rounded,
                      title: 'انضمام',
                      subtitle:
                          _connectionKind == NetworkConnectionKind.internet
                              ? 'أدخل رمز الدعوة'
                              : 'ابحث عن الداعي',
                      onTap: operationPending
                          ? null
                          : () => unawaited(_changeMode(false)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_isHost && state.mode == LocalNetworkMode.idle)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      backgroundColor: _accent,
                    ),
                    onPressed: operationPending ? null : _createRoom,
                    icon: operationPending
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            _connectionKind == NetworkConnectionKind.internet
                                ? Icons.public_rounded
                                : Icons.wifi_tethering_rounded,
                          ),
                    label: Text(
                      _connectionKind == NetworkConnectionKind.internet
                          ? 'إنشاء غرفة عبر الإنترنت'
                          : 'إنشاء غرفة على نفس الشبكة',
                    ),
                  )
                else if (!_isHost)
                  _connectionKind == NetworkConnectionKind.internet
                      ? _internetJoinPanel()
                      : _joinPanel(),
                if (_isHost || state.mode != LocalNetworkMode.idle) ...<Widget>[
                  if (!(_isHost && state.mode == LocalNetworkMode.idle))
                    _roomStatusCard(state, hostReady),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Icon(Icons.people_alt_rounded, color: _accent),
                              const SizedBox(width: 8),
                              const Flexible(
                                child: Text(
                                  'اللاعبون في الغرفة',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _playerStrip(state),
                          if (_isHost) ...<Widget>[
                            const SizedBox(height: 14),
                            if (hostReady &&
                                _arcadeBrowserGame != null &&
                                state.connectionKind ==
                                    NetworkConnectionKind.local) ...<Widget>[
                              OutlinedButton.icon(
                                onPressed: _preparingBrowser ||
                                        (state.players.length >= 2 &&
                                            _browserRoom == null)
                                    ? null
                                    : _showBrowserInvitation,
                                icon: const Icon(Icons.qr_code_2_rounded),
                                label: Text(_preparingBrowser
                                    ? 'جارٍ تجهيز الدعوة…'
                                    : 'دعوة الآيفون عبر Safari'),
                              ),
                              const SizedBox(height: 8),
                            ],
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 15,
                                ),
                                backgroundColor: canStart ? _accent : null,
                              ),
                              onPressed: canStart ? _start : null,
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: Text(
                                canStart
                                    ? (_usesInGameBrowserQr &&
                                            state.connectionKind ==
                                                NetworkConnectionKind.local
                                        ? 'فتح QR الكبير قبل اللعبة'
                                        : 'بدء اللعبة على الجميع')
                                    : 'بانتظار لاعب للبدء',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}
