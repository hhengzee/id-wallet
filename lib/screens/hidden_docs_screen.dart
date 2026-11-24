import 'package:flutter/material.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../widgets/glass.dart';

/// 已隐藏（设置－卡片管理，第 13 条）：列出左滑隐藏的卡片，
/// 每张可“取消隐藏”恢复回首页；与“最近删除”是两个独立入口。
class HiddenDocsScreen extends StatefulWidget {
  const HiddenDocsScreen({super.key});

  @override
  State<HiddenDocsScreen> createState() => _HiddenDocsScreenState();
}

class _HiddenDocsScreenState extends State<HiddenDocsScreen> {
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
    final docs = await _repo.getHidden();
    if (!mounted) return;
    setState(() {
      _typeNames = {for (final t in types) t.id: t.name};
      _docs = docs;
      _loading = false;
    });
  }

  Future<void> _unhide(DocumentRecord doc) async {
    await _repo.setHidden(doc, false);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已恢复到首页')),
    );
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
                      if (_docs.isEmpty)
                        const GlassContainer(
                          borderRadius: 14,
                          blurSigma: 14,
                          child: ListTile(
                            title: Text('暂无已隐藏的卡片'),
                            subtitle: Text('在首页左滑卡片点“隐藏”，可在这里恢复'),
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
                                  subtitle: Text(_docs[i].label),
                                  trailing: TextButton(
                                    onPressed: () => _unhide(_docs[i]),
                                    child: const Text('取消隐藏'),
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
              child: const FloatingGlassBar(title: '已隐藏'),
            ),
          ],
        ),
      ),
    );
  }
}
