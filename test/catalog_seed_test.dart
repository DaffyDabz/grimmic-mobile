/// The shelf Discover shows before the network answers.
///
/// Every row was a round trip to Gutendex, so with no connection Discover
/// was an empty screen with a spinner, and on a slow one it was empty for
/// several seconds.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/catalog.dart';
import 'package:grimmic/core/catalog_seed.dart';

void main() {
  group('the baked shelf', () {
    test('is the desktop\'s, all of it', () {
      expect(seedCatalogue.length, 483);
      expect(seedGenres.length, 12);
    });

    test('every book has somewhere to be fetched from', () {
      for (final e in seedCatalogue) {
        expect(e.gid, greaterThan(0), reason: e.title);
        expect(e.title, isNotEmpty);
        expect(e.epubUrl, contains('${e.gid}'));
        expect(e.coverUrl, contains('${e.gid}'));
      }
    });

    test('no book is listed twice', () {
      final seen = <int>{};
      final twice = seedCatalogue.where((e) => !seen.add(e.gid)).toList();
      expect(twice, isEmpty,
          reason: 'duplicates would show as two identical cards');
    });

    test('every genre named is a genre that has books', () {
      for (final g in seedGenres) {
        expect(seedCatalogue.where((e) => e.genre == g), isNotEmpty,
            reason: '$g is offered but empty');
      }
    });

    test('every book belongs to a named genre', () {
      for (final e in seedCatalogue) {
        expect(seedGenres, contains(e.genre), reason: e.title);
      }
    });

    test('the books people actually come for are in it', () {
      final titles = seedCatalogue.map((e) => e.title.toLowerCase()).toList();
      for (final want in [
        'pride and prejudice',
        'treasure island',
        'dracula',
        'frankenstein',
      ]) {
        expect(titles.any((t) => t.contains(want)), isTrue, reason: want);
      }
    });
  });

  group('merging the network in', () {
    /// The same rule the screen uses: live first, then the rest of the
    /// baked shelf. A row must GROW when the network answers.
    List<CatalogEntry> merge(List<CatalogEntry> live, List<CatalogEntry> seed) {
      final seen = {for (final e in live) e.gid};
      return [...live, ...seed.where((e) => seen.add(e.gid))];
    }

    final seed = seedCatalogue.take(3).toList();

    test('live results come first', () {
      final live = [
        const CatalogEntry(gid: 99999, title: 'Fresh', author: 'A')
      ];
      final out = merge(live, seed);
      expect(out.first.gid, 99999);
      expect(out.length, seed.length + 1);
    });

    test('a book in both appears once', () {
      final live = [
        CatalogEntry(gid: seed.first.gid, title: 'Same book', author: 'A'),
      ];
      final out = merge(live, seed);
      expect(out.where((e) => e.gid == seed.first.gid).length, 1);
      expect(out.first.title, 'Same book',
          reason: 'the live copy is the fresher one');
    });

    test('no network at all leaves the shelf exactly as it was', () {
      expect(merge(const [], seed), seed);
    });
  });
}
