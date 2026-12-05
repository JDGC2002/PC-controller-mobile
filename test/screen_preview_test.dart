import 'package:flutter_test/flutter_test.dart';
import 'package:pc_controller/screen_preview.dart';

void main() {
  test('live monitor selection keeps the temporary display operation', () {
    final preview = ScreenPreview();
    addTearDown(preview.dispose);
    preview.configure(
      Uri.parse('wss://127.0.0.1/control'),
      'pin',
      monitor: true,
      adaptive: true,
      region: true,
      adapt: true,
      adaptAcrossMonitors: true,
      liveSelection: true,
    );
    final request = preview.begin();
    final scope = preview.monitorSession;
    const monitors = [
      {'id': 'a', 'index': 1, 'primary': true, 'width': 1920, 'height': 1080},
      {'id': 'b', 'index': 2, 'primary': false, 'width': 1366, 'height': 768},
    ];
    preview.acceptDisplays(request, 'a', monitors, blocked: false);
    preview.updateDisplayAdaptation({
      'id': request,
      'status': 'kept',
      'operation': 'temporary-mode',
    });

    final second = preview.switchDisplay('b');
    final third = preview.switchDisplay('a');
    preview.acceptSelection(request, third, 'a', monitors, blocked: false);
    preview.acceptSelection(request, second, 'b', monitors, blocked: false);

    expect(preview.selectedDisplay, 'a');
    expect(preview.requestId, request);
    expect(preview.monitorSession, scope);
    expect(preview.displayAdaptation?['operation'], 'temporary-mode');
    preview.stop();
    expect(preview.monitorSession, isNull);
  });
}
