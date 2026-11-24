import 'package:flutter/material.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../widgets/glass.dart';

/// 最近删除（设置－卡片管理，第 14 条）：删除后 30 天内可恢复的卡片。
/// 每张显示剩余天数，可“恢复”回首页，也可“彻底删除”（弹确认后立即
/// 销毁，含照片文件）。打开本页时先清理超过 30 天的卡片；
/// 与“已隐藏”是两个独立入口。
class RecentlyDeletedScreen extends StatefulWidget {
  const RecentlyDeletedScreen({super.key});

  @override
  State<RecentlyDeletedScreen> createState() => _RecentlyDeletedScreenState();
}

class _RecentlyDeletedScreenState extends State<RecentlyDeletedScreen> {
  final _repo = DocumentRepository.instance;

  List<DocumentRecord> _docs = [];
  Map<String, String> _typeNames = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final types = await _repo.getTypes();
    // getRecentlyDeleted 内部先清理过期（超过 30 天）的再返回列表。
    final docs = await _repo.getRecentlyDeleted();
    if (!mounted) return;
    setState(() {
      _typeNames = {for (final t in types) t.id: t.name};
      _docs = docs;
      _loading = false;
    });
  }

  String _remainingLabel(DocumentRecord doc) {
    final days = doc.trashDaysRemaining;
    if (days == null) return '';
    if (days <= 0) return '今天到期';
    return '剩余 $days 天';
  }

  Future<void> _restore(DocumentRecord doc) async {
    await _repo.restoreDocument(doc);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已恢复到首页')),
    );
    _load();
  }

  Future<void> _permanentlyDelete(DocumentRecord doc) async {
    final typeName = _typeNames[doc.typeId] ?? doc.typeId;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('彻底删除「$typeName」？'),
        content: const Text('将立即销毁这张证件及其全部照片，此操作无法恢复。'),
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
            child: const Text('彻底删除'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    await _repo.permanentlyDelete(doc);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已彻底删除')),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topPadding = MediaQuery.paddingOf(context).top;
    return Scaffold(
      body: GlassBackground(
        child: Stack(
          children: [
            _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding:
                        EdgeInsets.fromLTRB(16, topPadding + 72, 16, 32),
                    children: [
                      if (_docs.isEmpty)
                        const GlassContainer(
                          borderRadius: 14,
                          blurSigma: 14,
                          child: ListTile(
                            title: Text('最近删除为空'),
                            subtitle: Text('删除的卡片会在这里保留 30 天，逾期自动彻底删除'),
                          ),
                        )
                      else
                        GlassContainer(
                          borderRadius: 14,
                          blurSigma: 14,
                          child: Column(
                            children: [
                              for (var i = 0; i < _docs.length; i++) ...[
                                if (i > 0) const Divider(height: 1),
                                ListTile(
                                  title: Text(
                                    _typeNames[_docs[i].typeId] ??
                                        _docs[i].typeId,
                                  ),
                                  subtitle: Text(
                                    '${_docs[i].label} · ${_remainingLabel(_docs[i])}',
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      TextButton(
                                        onPressed: () =>
                                            _restore(_docs[i]),
                                        child: const Text('恢复'),
                                      ),
                                      TextButton(
                                        onPressed: () =>
                                            _permanentlyDelete(_docs[i]),
                                        child: Text(
                                          '彻底删除',
                                          style: TextStyle(
                                            color: theme.colorScheme.error,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
            Positioned(
              top: topPadding + 8,
              left: 12,
              right: 12,
              child: const FloatingGlassBar(title: '最近删除'),
            ),
          ],
        ),
      ),
    );
  }
}
