import 'package:flutter/material.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../widgets/glass.dart';

/// 成员管理（设置－卡片管理）：查看全部家庭成员、添加成员。
/// 首页顶部的成员胶囊是原入口（筛选 + 添加），保持不变；
/// 这里是设置里的同一份功能（只看与添加，不改名、不删除成员）。
class MembersScreen extends StatefulWidget {
  const MembersScreen({super.key});

  @override
  State<MembersScreen> createState() => _MembersScreenState();
}

class _MembersScreenState extends State<MembersScreen> {
  final _repo = DocumentRepository.instance;

  List<Member> _members = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final members = await _repo.getMembers();
    if (!mounted) return;
    setState(() {
      _members = members;
      _loading = false;
    });
  }

  /// 添加成员：与首页成员选择器里的添加对话框同一份文案
  /// （名字最多 8 个字；第一位创建的成员自动为主成员）。
  /// 不用 TextEditingController：对话框退出动画期间若重建输入框，
  /// 已 dispose 的 controller 会抛“used after being disposed”；
  /// 一次性输入用 onChanged 取值即可。
  Future<void> _addMember() async {
    var name = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加成员'),
        content: TextField(
          autofocus: true,
          maxLength: 8,
          decoration: const InputDecoration(
            labelText: '成员名字',
            hintText: '如：宝宝、妈妈',
          ),
          onChanged: (value) => name = value.trim(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    if (confirmed != true || name.isEmpty || !mounted) return;
    await _repo.createMember(name);
    _load();
  }

  @override
  Widget build(BuildContext context) {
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
                      GlassContainer(
                        borderRadius: 14,
                        blurSigma: 14,
                        child: Column(
                          children: [
                            if (_members.isEmpty)
                              const ListTile(
                                title: Text('暂无成员'),
                                subtitle: Text('添加成员后可按成员筛选证件'),
                              )
                            else
                              for (final m in _members)
                                ListTile(
                                  leading: const Icon(Icons.person_outline),
                                  title: Text(m.name),
                                  subtitle: m.isPrimary
                                      ? const Text('主成员')
                                      : null,
                                ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.add),
                              title: const Text('添加成员'),
                              trailing:
                                  const Icon(Icons.chevron_right),
                              onTap: _addMember,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
            Positioned(
              top: topPadding + 8,
              left: 12,
              right: 12,
              child: const FloatingGlassBar(title: '成员管理'),
            ),
          ],
        ),
      ),
    );
  }
}
