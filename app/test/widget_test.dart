import 'package:flutter_test/flutter_test.dart';
import 'package:racer/format.dart';

void main() {
  test('lap time format', () {
    expect(fmtLap(83456), '1:23.456');
    expect(fmtDuration(3725), '1:02:05');
    expect(fmtDelta(-1234), '-1.23');
  });
}
