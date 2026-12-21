import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_kit/lazy_thumbnail.dart';
import 'package:visibility_detector/visibility_detector.dart';

void main() {
  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  });

  testWidgets('no thumbnail: shows the placeholder and asks for one once on screen',
      (tester) async {
    var asked = 0;
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: 100,
        height: 100,
        child: LazyThumbnail(
          id: 'p1',
          url: null,
          placeholder: const Text('placeholder'),
          onVisibleWithoutUrl: () => asked++,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('placeholder'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(asked, 1);
  });

  testWidgets('with a thumbnail on screen: builds the image at thumb size',
      (tester) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: 100,
        height: 100,
        child: LazyThumbnail(
          id: 'p2',
          url: 'https://example.com/thumb.jpg',
          placeholder: Text('placeholder'),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<ResizeImage>());
    expect((image.image as ResizeImage).width, 400);
  });
}
