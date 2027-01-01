/*
 * This file is part of wger Workout Manager <https://github.com/wger-project>.
 * Copyright (c) 2026 wger Team
 *
 * wger Workout Manager is free software: you can redistribute it and/or modify
 * it under the terms of the GNU Affero General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU Affero General Public License for more details.
 *
 * You should have received a copy of the GNU Affero General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-direction-A-PLAN.md
// The photos: two beside each other with their day below, and one large with what can be done with it.

import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/platform.dart';
import 'package:wger/core/widgets/confirm_delete_dialog.dart';
import 'package:wger/core/widgets/wger_image.dart';
import 'package:wger/features/gallery/models/image.dart';
import 'package:wger/features/gallery/providers/gallery_notifier.dart';
import 'package:wger/features/gallery/widgets/forms.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/more/freya_more.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

const _radius = BorderRadius.all(Radius.circular(14));

class FreyaPhotosPage extends ConsumerWidget {
  const FreyaPhotosPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    // A photo goes straight to the server
    final online = ref.watch(networkStatusProvider);
    final state = ref.watch(galleryProvider);
    final photos = state.value;
    final add = isDesktop || !online
        ? null
        : () => freyaOpenForm(
            context,
            t.newPhoto,
            ImageForm(),
            list: true,
          );
    // Large text needs the width: the date on one line, the note in full
    final columns = freyaBigText(context)
        ? 1
        : math.max(2, MediaQuery.sizeOf(context).width ~/ 240);
    return FreyaPage(
      title: t.photos,
      actions: [
        if (!isDesktop) FreyaBarButton(icon: Icons.add_rounded, label: t.newPhoto, onPressed: add),
      ],
      children: [
        if (!online)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FreyaFact(t.offline, icon: Icons.cloud_off_rounded),
          ),
        if (photos == null && state.hasError)
          FreyaNoteCard(
            sign: Icons.photo_outlined,
            title: t.notLoaded,
            titleLabel: t.notLoadedNamed(t.photos),
            button: t.tryAgain,
            icon: Icons.refresh_rounded,
            iconOnly: true,
            onPressed: () => ref.invalidate(galleryProvider),
          )
        else if (photos == null)
          FreyaLoadingCard(title: t.photos, heights: const [120, 18])
        else if (photos.isEmpty)
          FreyaNoteCard(
            sign: Icons.photo_outlined,
            title: t.noPhotos,
            button: isDesktop ? null : t.photo,
            buttonLabel: t.newPhoto,
            icon: Icons.add_rounded,
            primary: true,
            onPressed: add,
          )
        else
          for (final row in photos.slices(columns))
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  for (var i = 0; i < columns; i++)
                    Expanded(child: i < row.length ? _Thumb(row[i]) : const SizedBox.shrink()),
                ],
              ),
            ),
      ],
    );
  }
}

/// "Foto, 27 de dezembro de 2026, Fim do ciclo".
String _spoken(BuildContext context, GalleryImage photo) => [
  FreyaTexts.of(context).photo,
  freyaDayOfYear(context, photo.date, spoken: true),
  if (photo.description.isNotEmpty) photo.description,
].join(', ');

class _Thumb extends StatelessWidget {
  const _Thumb(this.photo);

  final GalleryImage photo;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      button: true,
      label: _spoken(context, photo),
      excludeSemantics: true,
      onTap: () => _open(context),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 3 / 4,
              child: DecoratedBox(
                decoration: BoxDecoration(color: c.card, borderRadius: _radius),
                child: LayoutBuilder(
                  builder: (context, box) => WgerImage(
                    mediaPath: photo.imagePath,
                    width: box.maxWidth,
                    height: box.maxHeight,
                    // A whole photo of a phone for each would fill the memory. This is wide enough for one
                    // taken sideways, which is cut to this height
                    cacheWidth: (box.maxHeight * 4 / 3 * MediaQuery.devicePixelRatioOf(context))
                        .round(),
                    borderRadius: _radius,
                    errorWidget: const _NoPicture(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(freyaDayOfYear(context, photo.date), style: text.titleSmall),
            if (photo.description.isNotEmpty)
              Text(
                photo.description,
                maxLines: freyaBigText(context) ? null : 2,
                overflow: freyaBigText(context) ? null : TextOverflow.ellipsis,
                style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
              ),
          ],
        ),
      ),
    );
  }

  void _open(BuildContext context) => unawaited(
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => FreyaPhotoPage(photo.id!))),
  );
}

class _NoPicture extends StatelessWidget {
  const _NoPicture();

  @override
  Widget build(BuildContext context) => Center(
    child: FreyaIcon(
      Icons.broken_image_outlined,
      size: 32,
      color: FreyaColors.of(context).secondaryLabel,
      semanticLabel: FreyaTexts.of(context).notLoadedNamed(FreyaTexts.of(context).photo),
    ),
  );
}

enum _PhotoAction { edit, delete }

/// One photo as large as the page; the others are a swipe away.
class FreyaPhotoPage extends ConsumerStatefulWidget {
  const FreyaPhotoPage(this.id, {super.key});

  /// The one opened.
  final int id;

  @override
  ConsumerState<FreyaPhotoPage> createState() => _FreyaPhotoPageState();
}

class _FreyaPhotoPageState extends ConsumerState<FreyaPhotoPage> {
  late final PageController _pages;
  late int _page;

  /// The one shown: a photo added or given another date moves the others.
  late int? _id = widget.id;

  @override
  void initState() {
    super.initState();
    final photos = ref.read(galleryProvider).value ?? const [];
    _page = math.max(0, photos.indexWhere((p) => p.id == widget.id));
    _pages = PageController(initialPage: _page);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _show(int page) => setState(() {
    _page = page;
    _id = ref.read(galleryProvider).value?.elementAtOrNull(page)?.id;
  });

  /// Stays with the photo shown when the list changes; with the one in its place when it is gone.
  void _follow(List<GalleryImage> photos) {
    final at = photos.indexWhere((p) => p.id == _id);
    final page = at < 0 ? math.min(_page, photos.length - 1) : at;
    if (page < 0) {
      return;
    }
    setState(() {
      _page = page;
      _id = photos[page].id;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pages.hasClients && _pages.page?.round() != page) {
        _pages.jumpToPage(page);
      }
    });
  }

  /// The form writes into what it is given before anything is saved, so it gets a copy.
  Future<void> _edit(GalleryImage photo) async {
    final copy = GalleryImage(
      id: photo.id,
      date: photo.date,
      imagePath: photo.imagePath,
      description: photo.description,
    );
    await Navigator.pushNamed(
      context,
      FormScreen.routeName,
      arguments: FormScreenArguments(
        FreyaTexts.of(context).editPhoto,
        hasListView: true,
        ImageForm(copy),
      ),
    );
    // With another picture all of it is saved on the server, and comes back with the next sync only
    if (mounted && copy.imagePath != photo.imagePath) {
      setState(
        () => photo
          ..imagePath = copy.imagePath
          ..date = copy.date
          ..description = copy.description,
      );
    }
  }

  void _act(GalleryImage photo, _PhotoAction action) => switch (action) {
    _PhotoAction.edit => unawaited(_edit(photo)),
    _PhotoAction.delete => unawaited(
      showConfirmDeleteDialog(
        context,
        itemName: '${FreyaTexts.of(context).photo}, ${freyaDayOfYear(context, photo.date)}',
        onConfirm: () => ref.read(galleryProvider.notifier).deleteImage(photo),
        onDeleted: () => Navigator.of(context).pop(),
      ),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    ref.listen(galleryProvider, (_, next) => _follow(next.value ?? const []));
    final photos = ref.watch(galleryProvider).value ?? const <GalleryImage>[];
    if (photos.isEmpty) {
      return Scaffold(appBar: AppBar());
    }
    final page = math.min(_page, photos.length - 1);
    final photo = photos[page];
    return Scaffold(
      appBar: AppBar(
        title: Text(freyaDayOfYear(context, photo.date)),
        actions: [
          freyaMenu<_PhotoAction>(
            label: t.more,
            items: [
              if (!isDesktop) (_PhotoAction.edit, Icons.edit_rounded, t.editPhoto),
              (_PhotoAction.delete, Icons.delete_outline_rounded, t.deletePhoto),
            ],
            onSelected: (action) => _act(photo, action),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _pages,
                itemCount: photos.length,
                onPageChanged: _show,
                itemBuilder: (context, i) => Semantics(
                  image: true,
                  label: _spoken(context, photos[i]),
                  value: t.nOf(i + 1, photos.length),
                  excludeSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Center(
                      child: WgerImage(
                        mediaPath: photos[i].imagePath,
                        fit: BoxFit.contain,
                        borderRadius: _radius,
                        errorWidget: const _NoPicture(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (photo.description.isNotEmpty)
              ConstrainedBox(
                // A long one scrolls: the photo keeps the larger part
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.25),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(photo.description, style: text.bodyLarge),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: ExcludeSemantics(
                child: Text(
                  t.nOf(page + 1, photos.length),
                  style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
