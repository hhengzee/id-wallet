import 'package:flutter/material.dart';

import '../models/document.dart';
import '../services/card_color_theme_service.dart';
import '../services/document_repository.dart';
import '../services/lock_service.dart';
import '../utils/card_colors.dart';
import '../widgets/apple_design.dart';
import '../widgets/glass.dart';
import 'change_pin_screen.dart';
import 'hidden_docs_screen.dart';
import 'members_screen.dart';
import 'recently_deleted_screen.dart';

/// 设置：应用锁状态（强制开启，不可关闭）、到期提醒、证件类型管理、清空数据。
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _lock = LockService.instance;
  final _settings = SettingsService.instance;
  final _repo = DocumentRepository.instance;

  bool _hasPin = false;
  BiometricKind _bioKind = BiometricKind.none;
  bool _remindersEnabled = true;
  CardColorTheme _colorTheme = CardColorTheme.colorlab;
  List<DocumentType> _types = [];
  int _hiddenCount = 0;
  int _deletedCount = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final hasPin = await _lock.hasPin;
    final bioKind = await _lock.biometricKind;
    final reminders = await _settings.remindersEnabled;
    final colorTheme = CardColorThemeService.instance.current;
    final types = await _repo.getTypes();
    final hidden = await _repo.getHidden();
    // getRecentlyDeleted 内部先清理过期（超过 30 天）的再计数。
    final deleted = await _repo.getRecentlyDeleted();
    if (!mounted) return;
    setState(() {
      _hasPin = hasPin;
      _bioKind = bioKind;
      _remindersEnabled = reminders;
      _colorTheme = colorTheme;
      _types = types;
      _hiddenCount = hidden.length;
      _deletedCount = deleted.length;
      _loading = false;
    });
  }

  /// 打开卡片管理里的子页，回来后刷新张数。
  Future<void> _openCardManagement(Widget page) async {
    await Navigator.of(context).push(
      ApplePageRoute(builder: (_) => page),
    );
    _load();
  }

  Future<void> _toggleReminders(bool value) async {
    await _settings.setRemindersEnabled(value);
    await _repo.rescheduleAllReminders();
    _load();
  }

  /// 切换卡片颜色主题：写盘＋立即换色，不用重启（首页卡堆监听
  /// CardColorThemeService 的 notifier，设置页本身不受卡片配色影响）。
  Future<void> _setColorTheme(CardColorTheme theme) async {
    if (theme == _colorTheme) return;
    await CardColorThemeService.instance.setTheme(theme);
    if (!mounted) return;
    setState(() => _colorTheme = theme);
  }

  Future<void> _changePin() async {
    await Navigator.of(context).push(
      ApplePageRoute(builder: (_) => const ChangePinScreen()),
    );
    _load();
  }

  Future<void> _addCustomType() async {
    final nameController = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建证件类型'),
        content: TextField(
          controller: nameController,
          autofocus: true,
          maxLength: 10,
          decoration: const InputDecoration(
            labelText: '类型名称',
            hintText: '如：结婚证、房产证',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(nameController.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    nameController.dispose();
    if (name == null || name.isEmpty) return;
    await _repo.createCustomType(name, 'custom');
    _load();
  }

  Future<void> _renameType(DocumentType type) async {
    final controller = TextEditingController(text: type.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重命名类型'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 10,
          decoration: const InputDecoration(labelText: '类型名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || name == type.name) return;
    await _repo.renameCustomType(type, name);
    _load();
  }

  Future<void> _deleteType(DocumentType type) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除类型「${type.name}」？'),
        content: const Text('该类型下不能有任何证件，否则无法删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _repo.deleteCustomType(type.id);
    } on StateError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
    _load();
  }

  Future<void> _deleteAllData() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除全部数据？'),
        content: const Text('将删除所有证件、照片和自定义类型，此操作无法恢复。应用锁设置不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('全部删除'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await _repo.deleteAllData();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已删除全部数据')));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final customTypes = _types.where((t) => !t.isBuiltin).toList();
    final bioName = _bioKind == BiometricKind.face ? '面容 ID' : '指纹';
    final bioSubtitle = switch (_bioKind) {
      BiometricKind.none =>
        '未录入面容 ID，将使用密码解锁；在系统设置中录入后自动启用',
      _ => '已启用（跟随系统设置），打开应用时优先验证',
    };
    // 第 10 条：顶部导航栏改成长条悬浮玻璃（与首页顶部按钮同款），
    // 浮在内容上方；内容滚动时玻璃条不动。
    final topPadding = MediaQuery.paddingOf(context).top;
    return Scaffold(
      // 设置页统一用顶部悬浮按键同一套玻璃质感（第 6 条）：
      // GlassBackground 渐变底（与首页同款）+ 玻璃卡片，
      // 不用默认的不透明脚手架底色。
      body: GlassBackground(
        child: Stack(
          children: [
            _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding:
                        EdgeInsets.fromLTRB(16, topPadding + 72, 16, 32),
                    children: [
                _sectionTitle(context, '安全'),
                _card(context, [
                  const ListTile(
                    leading: Icon(Icons.lock_outline),
                    title: Text('应用锁'),
                    subtitle: Text('始终开启：每次打开应用或从后台返回时都需要验证身份'),
                  ),
                  ListTile(
                    leading: Icon(
                      _bioKind == BiometricKind.face
                          ? Icons.face
                          : _bioKind == BiometricKind.fingerprint
                              ? Icons.fingerprint
                              : Icons.face_outlined,
                    ),
                    title: Text(bioName),
                    subtitle: Text(bioSubtitle),
                  ),
                  if (_hasPin)
                    ListTile(
                      leading: const Icon(Icons.password_outlined),
                      title: const Text('修改解锁密码'),
                      subtitle: const Text('面容 ID 不可用时用密码解锁'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _changePin,
                    ),
                ]),
                const SizedBox(height: 24),
                _sectionTitle(context, '提醒'),
                _card(context, [
                  SwitchListTile(
                    title: const Text('到期提醒'),
                    subtitle: const Text('到期前 30 天、7 天、1 天本地提醒'),
                    value: _remindersEnabled,
                    onChanged: _toggleReminders,
                  ),
                ]),
                const SizedBox(height: 24),
                _sectionTitle(context, '卡片颜色'),
                _card(context, [
                  _colorThemeTile(
                    context,
                    theme: CardColorTheme.wallet,
                    title: '真实卡面',
                    subtitle: '像真实卡片的实色卡面，白字',
                  ),
                  _colorThemeTile(
                    context,
                    theme: CardColorTheme.moonwhite,
                    title: '月光白',
                    subtitle: '近白卡面，深字，点缀用饱和亮色',
                  ),
                  _colorThemeTile(
                    context,
                    theme: CardColorTheme.colorblock,
                    title: '白底大色块',
                    subtitle: '近白卡面，左侧一条醒目的饱和色块',
                  ),
                  _colorThemeTile(
                    context,
                    theme: CardColorTheme.vivid,
                    title: '深色',
                    subtitle: '鲜明的深色卡面，白字',
                  ),
                  _colorThemeTile(
                    context,
                    theme: CardColorTheme.light,
                    title: '浅色',
                    subtitle: '明亮的浅色卡面，深字',
                  ),
                  _colorThemeTile(
                    context,
                    theme: CardColorTheme.colorlab,
                    title: '实验室配色',
                    subtitle: '浅灰上部＋细色带＋大色块，8 款参考图配色',
                  ),
                  _colorThemeTile(
                    context,
                    theme: CardColorTheme.solid,
                    title: '纯色',
                    subtitle: '实验室配色大色块色做整张纯色',
                  ),
                  _colorThemeTile(
                    context,
                    theme: CardColorTheme.badge,
                    title: '徽章亮色',
                    subtitle: '彩色徽章照片里的扁平亮色',
                  ),
                ]),
                const SizedBox(height: 24),
                _sectionTitle(context, '卡片管理'),
                _card(context, [
                  ListTile(
                    leading: const Icon(Icons.people_outline),
                    title: const Text('成员管理'),
                    subtitle: const Text('查看与添加家庭成员'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        _openCardManagement(const MembersScreen()),
                  ),
                  ListTile(
                    leading: const Icon(Icons.visibility_off_outlined),
                    title: const Text('已隐藏'),
                    subtitle: Text(
                      _hiddenCount == 0 ? '暂无已隐藏的卡片' : '$_hiddenCount 张',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        _openCardManagement(const HiddenDocsScreen()),
                  ),
                  ListTile(
                    leading: const Icon(Icons.delete_outline),
                    title: const Text('最近删除'),
                    subtitle: Text(
                      _deletedCount == 0
                          ? '暂无删除的卡片'
                          : '$_deletedCount 张 · 30 天内可恢复',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _openCardManagement(
                      const RecentlyDeletedScreen(),
                    ),
                  ),
                ]),
                const SizedBox(height: 24),
                Row(
                  children: [
                    _sectionTitle(context, '自定义证件类型'),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _addCustomType,
                      icon: const Icon(Icons.add),
                      label: const Text('新建类型'),
                    ),
                  ],
                ),
                _card(context, [
                  if (customTypes.isEmpty)
                    const ListTile(
                      title: Text('暂无自定义类型'),
                      subtitle: Text('新建类型后可在添加证件时选择'),
                    )
                  else
                    for (final t in customTypes)
                      ListTile(
                        title: Text(t.name),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: '重命名',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => _renameType(t),
                            ),
                            IconButton(
                              tooltip: '删除',
                              icon: const Icon(Icons.delete_outlined),
                              onPressed: () => _deleteType(t),
                            ),
                          ],
                        ),
                      ),
                ]),
                const SizedBox(height: 24),
                _sectionTitle(context, '关于'),
                _card(context, const [
                  ListTile(
                    title: Text('证件夹夹'),
                    subtitle: Text('所有证件照片与信息只保存在本机，不联网、不上传、不备份到云端。'),
                  ),
                ]),
                const SizedBox(height: 24),
                _sectionTitle(context, '危险操作'),
                _card(context, [
                  ListTile(
                    title: Text(
                      '删除全部数据',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _deleteAllData,
                  ),
                ]),
              ],
            ),
            // 顶部悬浮玻璃长条（第 10 条）：浮在内容上方，滚动时不动。
            Positioned(
              top: topPadding + 8,
              left: 12,
              right: 12,
              child: const FloatingGlassBar(title: '设置'),
            ),
          ],
        ),
      ),
    );
  }

  /// “卡片颜色”选项的一行：四个小色块预览（该主题下身份证、
  /// 护照、驾驶证、保险的上档色）＋名称＋选中打勾；点一下即切换。
  Widget _colorThemeTile(
    BuildContext context, {
    required CardColorTheme theme,
    required String title,
    required String subtitle,
  }) {
    final selected = _colorTheme == theme;
    return ListTile(
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final color in themeSwatches(theme))
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context)
                        .colorScheme
                        .outlineVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: selected
          ? Icon(
              Icons.check,
              color: Theme.of(context).colorScheme.primary,
            )
          : null,
      onTap: () => _setColorTheme(theme),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: AppText.section(context),
      ),
    );
  }

  /// 设置里的分组卡片（第 6 条）：与顶部悬浮按键同一套玻璃质感，
  /// 不用半透明纯色底。顶部导航条已是 FloatingGlassBar（第 10 条）。
  /// 第 1 条 v1.0.18：圆角 14 → 20，与展开面板、卡片圆角统一。
  Widget _card(BuildContext context, List<Widget> children) {
    return GlassContainer(
      borderRadius: 20,
      blurSigma: 14,
      child: Column(children: children),
    );
  }
}
