import 'package:dsh_app/eva/eva_cost_router.dart';
import 'package:dsh_app/eva/eva_memory_store.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EvaMemoryDatabase (SQLite FTS5 P2)', () {
    test('supports 3-layer CRUD and document chunk import', () {
      final db = EvaMemoryDatabase.openInMemory();
      addTearDown(db.dispose);

      final id = db.insert(
        layer: EvaMemoryLayer.profile,
        title: '开发者偏好',
        content: '偏好简体中文、极简毛玻璃界面与高度模块化代码',
        tags: '偏好 中文 UI',
      );
      expect(db.countAll(), 1);

      db.update(
        id: id,
        layer: EvaMemoryLayer.profile,
        title: '开发者核心偏好',
        content: '偏好简体中文、EVA 贰号机视觉与零冗余代码',
        tags: '偏好 EVA',
      );
      final hit = db.search('贰号机');
      expect(hit.items.length, 1);
      expect(hit.items.first.title, '开发者核心偏好');

      final chunks = db.importDocument(
        title: '架构手册.md',
        content: '第一段：介绍 SQLite FTS5 全文检索引擎的工作机制。\n\n第二段：介绍成本感知 T0 智能路由与一键上下文压缩。',
        chunkChars: 40,
      );
      expect(chunks, 2);
      expect(db.search('智能路由', layer: EvaMemoryLayer.knowledge).items.length, 1);

      db.delete(id);
      expect(db.countAll(), 2);
    });

    test('searches 1,000 indexed documents with P95 latency < 50 ms', () {
      final db = EvaMemoryDatabase.openInMemory();
      addTearDown(db.dispose);

      for (var i = 0; i < 1000; i++) {
        db.insert(
          layer: i % 4 == 0 ? EvaMemoryLayer.knowledge : EvaMemoryLayer.episodic,
          title: '本地文档 #$i',
          content: i == 777
              ? 'EVA 贰号机特别记录：MAGI 三联核心同步率达到 99.8%，离线检索校验通过。'
              : '常规工程日志条目 $i：记录 Flutter 布局优化、并发队列与移动端低功耗帧率调优数据。',
          tags: i == 777 ? 'EVA MAGI 同步率' : '日志 工程',
        );
      }
      expect(db.countAll(), 1000);

      final latencies = <int>[];
      for (var run = 0; run < 20; run++) {
        final res = db.search(run.isEven ? 'MAGI 同步率' : 'Flutter 低功耗');
        expect(res.items, isNotEmpty);
        if (run.isEven) {
          expect(res.items.first.title, '本地文档 #777');
        }
        latencies.add(res.elapsedMs);
      }
      latencies.sort();
      final p95 = latencies[(latencies.length * 0.95).floor().clamp(0, latencies.length - 1)];
      expect(p95, lessThan(50), reason: 'FTS5 1000-doc P95 latency was ${p95}ms');
    });
  });

  group('EvaCostRouter (T0 cheap routing P2)', () {
    test('prefers free/low-cost non-Antigravity models over flagship/AGY', () {
      const catalog = ModelCatalog(
        defaultSelection: ModelSelection(provider: 'agy', model: 'gemini-neon-high'),
        routableProviders: ['agy', 'deepseek', 'openrouter'],
        groups: [
          ProviderGroup('agy', 'Antigravity', [
            ModelInfo(provider: 'agy', id: 'gemini-flash-free', name: 'Gemini Flash Free'),
            ModelInfo(provider: 'agy', id: 'gemini-neon-high', name: 'Gemini Neon Pro'),
          ]),
          ProviderGroup('deepseek', 'DeepSeek', [
            ModelInfo(provider: 'deepseek', id: 'deepseek-v4.1-flash', name: 'DeepSeek V4.1 Flash'),
            ModelInfo(provider: 'deepseek', id: 'deepseek-v4-pro', name: 'DeepSeek V4 Pro'),
          ]),
          ProviderGroup('openrouter', 'OpenRouter', [
            ModelInfo(provider: 'openrouter', id: 'qwen-3:free', name: 'Qwen 3 Free'),
          ]),
        ],
        failures: [],
      );

      final best = pickBestT0Model(catalog);
      expect(best, isNotNull);
      expect(best!.id, 'qwen-3:free');
      expect(classifyModelTier(best), EvaModelTier.free);

      final pinned = pickBestT0Model(catalog, pinnedKey: 'deepseek\u0000deepseek-v4.1-flash');
      expect(pinned?.id, 'deepseek-v4.1-flash');
      expect(classifyModelTier(pinned!), EvaModelTier.lowCost);
    });
  });
}
