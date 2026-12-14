import 'package:flutter_test/flutter_test.dart';
import 'package:weft/domain/title_key.dart';

void main() {
  group('dramaTitleKey', () {
    test('剥离季集、年份与营销后缀', () {
      expect(dramaTitleKey('山城旧事 全集'), '山城旧事');
      expect(dramaTitleKey('山城旧事(2026)'), '山城旧事');
      expect(dramaTitleKey('山城旧事 第2季'), '山城旧事');
      expect(dramaTitleKey('山城旧事 第二季'), '山城旧事');
      expect(dramaTitleKey('山城旧事 高清 1080P'), '山城旧事');
    });

    test('全半角、大小写、标点与繁体归一', () {
      expect(dramaTitleKey('ＡＢＣ合成剧'), 'abc合成剧');
      expect(dramaTitleKey('山城·旧事'), '山城旧事');
      expect(dramaTitleKey('戀愛時光'), dramaTitleKey('恋爱时光'));
    });

    test('副标题不截断，不把前篇后篇合并', () {
      expect(dramaTitleKey('山城旧事：前篇'), isNot(dramaTitleKey('山城旧事：后篇')));
      expect(dramaTitleKey('山城旧事：前篇'), isNot(dramaTitleKey('山城旧事')));
    });

    test('短标题与占位词返回空串', () {
      expect(dramaTitleKey('合成'), '');
      expect(dramaTitleKey('合成剧'), '');
      expect(dramaTitleKey('全集'), '');
      expect(dramaTitleKey('正在更新'), '');
      expect(dramaTitleKey('第2集'), '');
      expect(dramaTitleKey(''), '');
    });

    test('同一剧名不同包装得到同一个键', () {
      expect(dramaTitleKey('戀愛時光 第2季 高清'), dramaTitleKey('恋爱时光'));
    });
  });
}
