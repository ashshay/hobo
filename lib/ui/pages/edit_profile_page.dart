import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/custom_images.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../widgets/capsule.dart';
import '../widgets/common.dart';
import '../widgets/custom_cover_actions.dart';
import '../widgets/glyphs.dart';
import '../widgets/remote_image.dart';

/// 个人资料编辑页：支持尝试通过微博网页接口更换头像、修改昵称/简介/性别；
/// 同时提供本机个人页头图管理与直达微博网页版账号设置页（复用登录 Cookie）。
class EditProfilePage extends StatefulWidget {
  const EditProfilePage({super.key, required this.user});

  final User user;

  @override
  State<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends State<EditProfilePage> {
  late final TextEditingController _name = TextEditingController(
    text: widget.user.name,
  );
  late final TextEditingController _bio = TextEditingController(
    text: widget.user.description,
  );
  late int _sex = widget.user.sex;
  bool _saving = false;
  bool _uploadingAvatar = false;

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _changeAvatar() async {
    if (_uploadingAvatar) return;
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
      maxWidth: 1024,
    );
    if (picked == null || !mounted) return;
    setState(() => _uploadingAvatar = true);
    try {
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      final repo = context.read<Repo>();
      await repo.uploadAvatar(
        bytes,
        mime: picked.mimeType ?? 'image/jpeg',
      );
      if (!mounted) return;
      showHoboToast(context, '头像已更新');
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      showHoboToast(context, e.toString(), level: BannerLevel.warning);
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  Future<void> _saveProfile() async {
    if (_saving) return;
    final repo = context.read<Repo>();
    final nextName = _name.text.trim();
    final nextBio = _bio.text.trim();
    final nameChanged = nextName.isNotEmpty && nextName != widget.user.name;
    final bioChanged = nextBio != widget.user.description;
    final sexChanged = _sex != widget.user.sex && (_sex == 1 || _sex == 2);
    if (!nameChanged && !bioChanged && !sexChanged) {
      showHoboToast(context, '资料没有变化');
      return;
    }
    setState(() => _saving = true);
    try {
      await repo.updateProfile(
        name: nameChanged ? nextName : null,
        description: bioChanged ? nextBio : null,
        gender: sexChanged ? (_sex == 1 ? 'm' : 'f') : null,
      );
      if (!mounted) return;
      showHoboToast(context, '资料已保存');
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      showHoboToast(context, e.toString(), level: BannerLevel.warning);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final scheme = context.colorScheme;
    final hasCustomCover = storedImageExists(
      settings.profileCoverFor(widget.user.id),
    );
    return HoboPage(
      title: '编辑资料',
      leading: const HoboBackButton(),
      actions: [
        HoboBarAction(
          label: _saving ? '保存中…' : '保存',
          onPressed: _saving ? null : _saveProfile,
        ),
      ],
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          pageTopInset(context),
          16,
          pageBottomInset(context),
        ),
        children: [
          HoboCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                GestureDetector(
                  onTap: _changeAvatar,
                  child: Stack(
                    alignment: Alignment.bottomRight,
                    children: [
                      Avatar(url: widget.user.avatar, size: 84),
                      Container(
                        width: 28,
                        height: 28,
                        decoration: ShapeDecoration(
                          color: scheme.primary,
                          shape: AppShape.full,
                        ),
                        alignment: Alignment.center,
                        child: _uploadingAvatar
                            ? ActivityIndicator(
                                size: 14,
                                color: scheme.onPrimary,
                              )
                            : GlyphIcon(
                                HoboGlyphs.camera,
                                size: 15,
                                color: scheme.onPrimary,
                              ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '点击更换微博头像（如被网页风控拦截，可前往下方网页版完成裁剪保存）',
                  textAlign: TextAlign.center,
                  style: AppTextStyle.caption1.of(context).copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          HoboCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '昵称',
                  style: AppTextStyle.caption1.of(context).copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _name,
                  maxLines: 1,
                  decoration: const InputDecoration(hintText: '输入昵称'),
                ),
                const SizedBox(height: 14),
                Text(
                  '简介',
                  style: AppTextStyle.caption1.of(context).copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _bio,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(hintText: '写一句介绍自己'),
                ),
                const SizedBox(height: 14),
                Text(
                  '性别',
                  style: AppTextStyle.caption1.of(context).copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                HoboCapsule<int>(
                  value: _sex,
                  onChanged: (v) => setState(() => _sex = v),
                  segments: const [(0, '保密'), (1, '男'), (2, '女')],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          HoboSection(
            title: '更多选项',
            footer: '微博网页端对改昵称/换头像有频率、会员或手机验证限制；若接口拒收，点下方可直达网页版（自动携带当前登录态）。',
            children: [
              HoboRow(
                title: hasCustomCover ? '更换个人页本地头图' : '设置个人页本地头图',
                subtitle: '仅本机显示，不同步到微博',
                leading: const GlyphIcon(HoboGlyphs.image, size: 20),
                showChevron: true,
                onPressed: () {
                  unawaited(chooseProfileCover(context, widget.user.id));
                },
              ),
              HoboRow(
                title: '打开微博网页版账号设置',
                subtitle: '支持官方头像裁剪、实名与安全验证',
                leading: const GlyphIcon(HoboGlyphs.openExternal, size: 20),
                showChevron: true,
                onPressed: () => openWeb(
                  context,
                  'https://account.weibo.com/set/index',
                  title: '微博账号设置',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
