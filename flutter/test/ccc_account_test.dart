import 'package:flutter_hbb/common/widgets/ccc_account.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('cccIsValidEmail', () {
    test('accepts ordinary addresses', () {
      expect(cccIsValidEmail('alice@example.com'), isTrue);
      expect(cccIsValidEmail('  a.b+c@mail.qq.com  '), isTrue);
    });

    test('refuses things the server would refuse', () {
      for (final bad in [
        '',
        'nobody',
        'a@b',
        'a b@example.com',
        'Bob <bob@example.com>',
        'a@@example.com',
        '${'a' * 60}@example.com',
      ]) {
        expect(cccIsValidEmail(bad), isFalse, reason: bad);
      }
    });
  });

  test('cccIsValidPassword checks the length only', () {
    expect(cccIsValidPassword('1234567'), isFalse);
    expect(cccIsValidPassword('12345678'), isTrue);
    expect(cccIsValidPassword('a' * 32), isTrue);
    expect(cccIsValidPassword('a' * 33), isFalse);
  });

  group('CccAccount.parseResponse', () {
    test('returns the body of a success', () {
      final data = CccAccount.parseResponse(200, '{"ok":true,"secret":"s3"}');
      expect(data['secret'], 's3');
    });

    test('turns a server error into code and message', () {
      expect(
        () => CccAccount.parseResponse(
            400, '{"error":"CODE_WRONG","message":"验证码不正确"}'),
        throwsA(isA<CccAccountError>()
            .having((e) => e.code, 'code', 'CODE_WRONG')
            .having((e) => e.message, 'message', '验证码不正确')),
      );
    });

    test('an error field wins over a 200 status', () {
      expect(() => CccAccount.parseResponse(200, '{"error":"Unauthorized"}'),
          throwsA(isA<CccAccountError>()));
    });

    test('copes with bodies that are not JSON objects', () {
      for (final body in ['', '<html>502</html>', '[1,2]', 'null']) {
        expect(
          () => CccAccount.parseResponse(502, body),
          throwsA(isA<CccAccountError>()
              .having((e) => e.code, 'code', 'HTTP_502')
              .having((e) => e.message, 'message', 'HTTP 502')),
          reason: body,
        );
      }
    });
  });
}
