import 'package:material_ui/material_ui.dart';
import 'package:sign_language_translator/screens/ZoomScreen.dart';

/// The original A–Z one-tap keyboard, kept byte-for-byte in behaviour.
///
/// It is the fallback when the camera is denied or unavailable and the
/// correction surface for recognised letters. Long-pressing a tile still opens
/// the sign reference in [ZoomScreen]; SPACE is only ever this explicit tap or
/// the camera panel's equivalent button.
class KeyboardPanel extends StatelessWidget {
  const KeyboardPanel({
    super.key,
    required this.onCharacter,
    required this.onSpace,
  });

  final ValueChanged<String> onCharacter;
  final VoidCallback onSpace;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 12.0,
        mainAxisSpacing: 12.0,
        childAspectRatio: 1.0,
      ),
      itemCount: 27, // A-Z + Space
      itemBuilder: (context, index) {
        if (index == 26) {
          return Semantics(
            container: true,
            button: true,
            excludeSemantics: true,
            label: 'Add space',
            onTap: onSpace,
            child: Material(
              color: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: colors.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onSpace,
                child: const Center(
                  child: Text(
                    "SPACE",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
          );
        }

        final String letter = String.fromCharCode(97 + index); // a-z
        final String imagePath = 'images/$letter.png';
        final String upper = letter.toUpperCase();

        return Semantics(
          container: true,
          button: true,
          excludeSemantics: true,
          label: 'Add $upper',
          onTap: () => onCharacter(letter),
          child: Material(
            color: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: colors.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onCharacter(letter),
              onLongPress: () {
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (context) => ZoomScreen(imageName: imagePath),
                  ),
                );
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: Image.asset(imagePath, fit: BoxFit.contain),
                  ),
                  Positioned(
                    bottom: 4,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        upper,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
