import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/html_text.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/store.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/emoji_panel.dart';
import '../widgets/glyphs.dart';
import '../widgets/mention_topic_picker.dart';
import '../widgets/remote_image.dart';
import '../widgets/weibo_text.dart';

/// 私信会话。列表是「最新在前」，界面用 reverse 铺，index 0 在屏幕最下面。
class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    required this.uid,
    this.gid = '',
    required this.name,
    this.avatar = '',
    this.initialDraft = '',
  });

  final String uid;
  final String gid;
  final String name;
  final String avatar;

  /// 从草稿箱点进来恢复的未发送草稿文本。
  final String initialDraft;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage>
    with SingleTickerProviderStateMixin {
  final List<ChatMessage> _messages = [];
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final TextEditingController _searchController = TextEditingController();
  late final AnimationController _emojiAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    reverseDuration: const Duration(milliseconds: 180),
  );
  late final CurvedAnimation _emojiCurve = CurvedAnimation(
    parent: _emojiAnim,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  Store? _store;
  Timer? _poll;
  bool _loading = true;
  bool _loadingMore = false;
  bool _loadMoreQueued = false;
  bool _atStart = false;
  bool _sending = false;
  bool _showEmoji = false;
  bool _searching = false;
  bool _muted = false;
  String _searchQuery = '';
  String? _error;
  String _myUid = '';

  bool get _isGroup => widget.gid.isNotEmpty;
  String get _convKey => _isGroup ? widget.gid : widget.uid;
  String get _draftKey => 'chat:$_convKey';

  @override
  void initState() {
    super.initState();
    _inputFocus.addListener(_onFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _store = context.read<Store>();
  }

  @override
  void dispose() {
    _saveDraftSync();
    _poll?.cancel();
    _inputFocus.removeListener(_onFocusChanged);
    _emojiCurve.dispose();
    _emojiAnim.dispose();
    _searchController.dispose();
    _inputFocus.dispose();
    _input.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_inputFocus.hasFocus && _showEmoji) {
      _setEmoji(false, focusAfterClose: false);
    }
  }

  void _saveDraftSync() {
    final store = _store;
    if (store == null || _convKey.isEmpty) return;
    final text = _input.text.trim();
    if (text.isEmpty) {
      store.removeDraftByKey(_draftKey);
      return;
    }
    store.addDraft(
      text,
      kind: DraftKind.chat,
      draftKey: _draftKey,
      targetId: widget.uid,
      targetGid: widget.gid,
      targetName: widget.name,
      targetAvatar: widget.avatar,
    );
  }

  void _setEmoji(bool show, {bool focusAfterClose = true}) {
    if (_showEmoji == show) return;
    final disabled = context.disableAnimations;
    setState(() => _showEmoji = show);
    if (show) {
      _inputFocus.unfocus();
      if (disabled) {
        _emojiAnim.value = 1.0;
      } else {
        _emojiAnim.forward();
      }
    } else {
      if (disabled) {
        _emojiAnim.value = 0.0;
      } else {
        _emojiAnim.reverse();
      }
      if (focusAfterClose) _inputFocus.requestFocus();
    }
  }

  Future<void> _init() async {
    final repo = context.read<Repo>();
    final store = _store;
    if (store != null) {
      _muted = store.isChatMuted(_convKey);
      final cached = store.cachedChatMessages(_convKey);
      if (cached.isNotEmpty && _messages.isEmpty) {
        _messages.addAll(cached);
      }
      if (widget.initialDraft.isNotEmpty) {
        _input.value = TextEditingValue(
          text: widget.initialDraft,
          selection: TextSelection.collapsed(offset: widget.initialDraft.length),
        );
      } else {
        final draft = store.draftForKey(_draftKey);
        if (draft != null && draft.text.isNotEmpty) {
          _input.value = TextEditingValue(
            text: draft.text,
            selection: TextSelection.collapsed(offset: draft.text.length),
          );
        }
      }
      if (mounted) setState(() {});
    }
    try {
      _myUid = await repo.ownUid();
    } on Object {
      _myUid = repo.session?.uid ?? '';
    }
    await _loadInitial();
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _pollNew());
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.read<Repo>().chat(
        uid: widget.uid,
        gid: widget.gid,
        count: 20,
        force: true,
      );
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(page.messages);
        _loading = false;
        _atStart = page.messages.length < 20;
      });
      _store?.saveChatMessages(_convKey, _messages);
      _markSeen();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _markSeen() {
    final newest = _newest();
    if (newest == null) return;
    final token = _isGroup ? widget.gid : (widget.uid);
    context.read<Repo>().store.markChatSeen(token, newest.id);
  }

  ChatMessage? _newest() {
    for (final message in _messages) {
      if (!message.pending && !message.failed) return message;
    }
    return _messages.isEmpty ? null : _messages.first;
  }

  ChatMessage? _oldest() {
    for (final message in _messages.reversed) {
      if (!message.pending && !message.failed) return message;
    }
    return null;
  }

  Future<void> _pollNew() async {
    final newest = _newest();
    if (newest == null || !mounted) return;
    try {
      final page = await context.read<Repo>().chat(
        uid: widget.uid,
        gid: widget.gid,
        sinceId: newest.id,
        count: 20,
        force: true,
      );
      if (!mounted || page.messages.isEmpty) return;
      final known = _messages.map((m) => m.id).toSet();
      final fresh = [
        for (final message in page.messages)
          if (!known.contains(message.id)) message,
      ];
      if (fresh.isEmpty) return;
      setState(() => _messages.insertAll(0, fresh));
      _store?.saveChatMessages(_convKey, _messages);
      _markSeen();
    } on Object {
      // 轮询失败下一轮再试。
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _atStart) return;
    final oldest = _oldest();
    if (oldest == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await context.read<Repo>().chat(
        uid: widget.uid,
        gid: widget.gid,
        maxId: oldest.id,
        count: 20,
      );
      if (!mounted) return;
      setState(() {
        _messages.addAll(page.messages);
        _loadingMore = false;
        _atStart = page.messages.isEmpty;
      });
      _store?.saveChatMessages(_convKey, _messages);
    } on Object {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _sendText() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    final repo = context.read<Repo>();
    _input.clear();
    _store?.removeDraftByKey(_draftKey);
    final local = ChatMessage(
      id: 'local-${DateTime.now().microsecondsSinceEpoch}',
      text: text,
      senderId: _myUid,
      recipientId: widget.uid,
      createdAt: '${DateTime.now().millisecondsSinceEpoch}',
      pending: true,
    );
    setState(() => _messages.insert(0, local));
    setState(() => _sending = true);
    try {
      final sent = await repo.sendChat(widget.uid, text, gid: widget.gid);
      if (!mounted) return;
      setState(() {
        final index = _messages.indexWhere((m) => m.id == local.id);
        if (sent != null) {
          if (index >= 0) {
            _messages[index] = sent;
          } else {
            _messages.insert(0, sent);
          }
        } else if (index >= 0) {
          _messages[index] = local.copyWith(pending: false);
        }
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        final index = _messages.indexWhere((m) => m.id == local.id);
        if (index >= 0) _messages[index] = local.copyWith(failed: true);
      });
      showHoboToast(context, e.toString(), level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendImages() async {
    final repo = context.read<Repo>();
    try {
      final picked = await ImagePicker().pickMultiImage(
        maxWidth: 1600,
        imageQuality: 88,
        limit: 9,
      );
      if (picked.isEmpty || !mounted) return;
      for (var i = 0; i < picked.length; i++) {
        final file = picked[i];
        final bytes = await file.readAsBytes();
        if (!mounted) return;
        showHoboToast(
          context,
          picked.length == 1
              ? '正在上传图片…'
              : '正在发送图片 ${i + 1}/${picked.length}…',
        );
        final fids = await repo.uploadChatImage(
          widget.uid,
          bytes,
          gid: widget.gid,
          mime: file.mimeType ?? 'image/jpeg',
        );
        final sent = await repo.sendChatImage(
          widget.uid,
          fids,
          gid: widget.gid,
        );
        if (!mounted) return;
        if (sent != null) {
          setState(() => _messages.insert(0, sent));
          _store?.saveChatMessages(_convKey, _messages);
        }
      }
    } on Object catch (e) {
      if (!mounted) return;
      showHoboToast(context, e.toString(), level: BannerLevel.error);
    }
  }

  void _toggleMute() {
    final next = !_muted;
    setState(() => _muted = next);
    _store?.setChatMuted(_convKey, next);
    showHoboToast(context, next ? '已开启该会话免打扰' : '已关闭免打扰');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return HoboPage(
      title: _searching ? '' : widget.name,
      titleWidget: _searching
          ? SearchField(
              controller: _searchController,
              autofocus: true,
              hintText: '搜索聊天记录',
              onChanged: (v) => setState(() => _searchQuery = v),
              onSubmitted: () =>
                  setState(() => _searchQuery = _searchController.text),
            )
          : null,
      leading: const HoboBackButton(),
      actions: _searching
          ? [
              TextButton(
                onPressed: () {
                  _searchController.clear();
                  setState(() {
                    _searching = false;
                    _searchQuery = '';
                  });
                },
                child: const Text('取消'),
              ),
            ]
          : [
              IconButton(
                onPressed: () => setState(() => _searching = true),
                tooltip: '搜索聊天记录',
                icon: const GlyphIcon(Glyphs.search, size: 19),
              ),
              IconButton(
                onPressed: _toggleMute,
                tooltip: _muted ? '关闭免打扰' : '会话免打扰',
                icon: GlyphIcon(
                  HoboGlyphs.bellOff,
                  size: 19,
                  color: _muted ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
              IconButton(
                onPressed: _loadInitial,
                tooltip: '刷新',
                icon: const GlyphIcon(HoboGlyphs.refresh, size: 19),
              ),
            ],
      body: Column(
        children: [
          Expanded(child: _buildMessages()),
          _buildComposer(),
        ],
      ),
    );
  }

  void _scheduleLoadMore() {
    if (_loadMoreQueued || _loadingMore || _atStart) return;
    _loadMoreQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadMoreQueued = false;
      if (mounted) _loadMore();
    });
  }

  Widget _buildMessages() {
    final query = _searchQuery.trim().toLowerCase();
    final visible = query.isEmpty
        ? _messages
        : [
            for (final m in _messages)
              if (chatPlainText(m.text).toLowerCase().contains(query)) m,
          ];
    if (_loading && _messages.isEmpty) {
      return const HoboLoading(label: '正在加载聊天记录…');
    }
    if (visible.isEmpty) {
      return HoboEmpty(
        title: query.isNotEmpty
            ? '没有找到匹配的消息'
            : (_error ?? '还没有消息'),
        message: query.isNotEmpty
            ? '已搜索本地缓存与已加载的 ${_messages.length} 条记录'
            : (_error == null ? '打个招呼吧' : '稍后再试'),
        action: query.isNotEmpty
            ? null
            : TextButton(onPressed: _loadInitial, child: const Text('重试')),
      );
    }
    final ownAvatar = context.read<Repo>().ownAvatar();
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        // 反过来铺的列表：滚到「最大 extent 之外」就是翻到了更早的消息。
        if (query.isEmpty &&
            notification.metrics.axis == Axis.vertical &&
            notification.metrics.pixels >
                notification.metrics.maxScrollExtent - 200) {
          _scheduleLoadMore();
        }
        return false;
      },
      child: ListView.builder(
        reverse: true,
        padding: EdgeInsets.fromLTRB(
          16,
          pageTopInset(context),
          16,
          12,
        ),
        itemCount: visible.length + 1,
        itemBuilder: (context, index) {
          if (index >= visible.length) {
            return _loadingMore && query.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Center(child: ActivityIndicator(size: 16)),
                  )
                : _atStart
                ? const SizedBox(height: 8)
                : const SizedBox.shrink();
          }
          final message = visible[index];
          final mine = message.senderId == _myUid;
          // 群聊里每条消息的发送者不同，头像跟着这条消息走；拿不到就退回会话对象。
          final peerUid = !mine && message.senderId.isNotEmpty
              ? message.senderId
              : widget.uid;
          return _Bubble(
            key: ValueKey(message.id),
            message: message,
            mine: mine,
            avatar: widget.avatar,
            ownAvatar: ownAvatar,
            onAvatarTap: peerUid.isEmpty
                ? null
                : () => openUserById(context, peerUid),
            onOwnAvatarTap: _myUid.isEmpty
                ? null
                : () => openUserById(context, _myUid),
            onRetry: message.failed
                ? () {
                    setState(() => _messages.remove(message));
                    _input.text = message.text;
                    _sendText();
                  }
                : null,
            onImageTap: () => openImages(
              context,
              pics: [
                Pic(
                  thumb: message.thumbUrl,
                  large: message.imageUrl,
                ),
              ],
              index: 0,
            ),
          );
        },
      ),
    );
  }

  Widget _buildComposer() {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final scheme = context.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: EdgeInsets.fromLTRB(
            8,
            8,
            8,
            _showEmoji ? 6 : 8 + bottom,
          ),
          color: scheme.surface,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                onPressed: _sendImages,
                tooltip: '发送图片（可多选）',
                icon: const GlyphIcon(HoboGlyphs.image, size: 22),
              ),
              IconButton(
                onPressed: () => _setEmoji(!_showEmoji),
                tooltip: '表情',
                icon: GlyphIcon(
                  HoboGlyphs.emoji,
                  size: 22,
                  color: _showEmoji ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(
                    maxHeight: 120,
                    minHeight: 40,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: ShapeDecoration(
                    color: scheme.surfaceContainerHigh,
                    shape: AppShape.all(context.corner(AppCorner.lg)),
                  ),
                  child: TextField(
                    controller: _input,
                    focusNode: _inputFocus,
                    minLines: 1,
                    maxLines: 5,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendText(),
                    decoration: const InputDecoration.collapsed(
                      hintText: '发消息…',
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                onPressed: _sendText,
                tooltip: '发送',
                icon: const GlyphIcon(HoboGlyphs.send, size: 22),
              ),
            ],
          ),
        ),
        SizeTransition(
          sizeFactor: _emojiCurve,
          alignment: Alignment.topCenter,
          child: WeiboEmojiPanel(
            height: 228,
            bottomPadding: bottom,
            onSelect: (phrase) => insertTextAtCursor(_input, phrase),
          ),
        ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    super.key,
    required this.message,
    required this.mine,
    required this.avatar,
    this.ownAvatar = '',
    this.onRetry,
    this.onImageTap,
    this.onAvatarTap,
    this.onOwnAvatarTap,
  });

  final ChatMessage message;
  final bool mine;
  final String avatar;
  final String ownAvatar;
  final VoidCallback? onRetry;
  final VoidCallback? onImageTap;

  /// 点对方头像进对方主页；点自己头像进自己的主页。
  final VoidCallback? onAvatarTap;
  final VoidCallback? onOwnAvatarTap;

  @override
  Widget build(BuildContext context) {
    if (message.isNotice) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Text(
            // 系统提示也可能带标签，私信正文里的表情是 `<img alt="[可爱]">`。
            chatPlainText(message.text),
            textAlign: TextAlign.center,
            style: AppTextStyle.caption1.of(context).copyWith(
              fontSize: 11,
              color: context.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final maxWidth = MediaQuery.sizeOf(context).width * 0.68;
    final content = message.isImage
        ? GestureDetector(
            onTap: onImageTap,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(context.corner(AppCorner.md)),
              child: RemoteImage(
                url: message.thumbUrl.isNotEmpty
                    ? message.thumbUrl
                    : message.imageUrl,
                width: maxWidth,
                height: maxWidth * 0.75,
                fit: BoxFit.cover,
              ),
            ),
          )
        : Container(
            constraints: BoxConstraints(maxWidth: maxWidth),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: ShapeDecoration(
              color: mine
                  ? context.colorScheme.primary
                  : context.colorScheme.surfaceContainerHigh,
              shape: AppShape.all(context.corner(AppCorner.lg)),
            ),
            // 私信正文是微博的富文本：表情是 `<img alt="[害羞]">`，链接是 `<a href>`。
            // 直接当纯文本贴出来就是一屏 HTML，这里按正文那套解析，表情内联成图片。
            child: WeiboText(
              html: message.text,
              onLink: (url) => handleLink(context, url),
              maxLines: 200,
              linkColor: mine
                  ? context.colorScheme.onPrimary
                  : context.colorScheme.primary,
              style: AppTextStyle.body.of(context).copyWith(
                fontSize: 14.5,
                height: 1.35,
                color: mine
                    ? context.colorScheme.onPrimary
                    : context.colorScheme.onSurface,
              ),
            ),
          );
    final bubble = Column(
      crossAxisAlignment: mine
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        content,
        const SizedBox(height: 3),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message.pending)
              Text(
                '发送中…',
                style: AppTextStyle.caption2.of(context).copyWith(
                  fontSize: 10,
                  color: context.colorScheme.onSurfaceVariant,
                ),
              )
            else if (message.failed)
              GestureDetector(
                onTap: onRetry,
                child: Text(
                  '发送失败，点击重试',
                  style: AppTextStyle.caption2.of(context).copyWith(
                    fontSize: 10,
                    color: context.colorScheme.error,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: mine
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!mine) ...[
            Avatar(url: avatar, size: 32, onTap: onAvatarTap),
            const SizedBox(width: 8),
          ],
          Flexible(child: bubble),
          if (mine) ...[
            const SizedBox(width: 8),
            Avatar(
              url: ownAvatar,
              size: 32,
              onTap: onOwnAvatarTap,
            ),
          ],
        ],
      ),
    );
  }
}
