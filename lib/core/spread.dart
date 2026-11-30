/// Two pages side by side, the way the book was printed.
///
/// A picture book is drawn as a SPREAD: one picture runs across both open
/// pages, and the gutter falls down the middle of it. Shown one page at a
/// time, half of every drawing is off screen. On a tablet held sideways
/// there is room for both, so this pairs them up.
///
/// The whole thing is index arithmetic, kept away from the widget so it can
/// be tested without a screen. Two rules matter:
///
///   * A PAGE INDEX IS THE READING POSITION. It is what a bookmark stores
///     and what the shelf's percentage is worked out from, and it must mean
///     the same thing whether spreads are on or off. So pairing never
///     renumbers pages — it only decides which ones are shown together.
///   * The OFFSET decides where pairing starts. A bound book opens on a
///     single cover and only then falls into spreads, so with offset 1 page
///     0 stands alone and pairing begins at 1. Get this wrong and every
///     drawing in the book is split down the middle — the pages are all
///     there, each one simply sits beside the wrong neighbour.
library;

/// The pages shown together at [spread], as page indices in reading order.
///
/// One entry for a page with no partner (the cover under offset 1, and the
/// last page of a book with an odd number left over), two otherwise.
List<int> pagesInSpread(int spread, int offset, int total) {
  if (total <= 0 || spread < 0) return const [];
  final o = offset == 0 ? 0 : 1;
  if (o == 1 && spread == 0) return const [0]; // the cover, on its own
  final start = o == 1 ? 1 + (spread - 1) * 2 : spread * 2;
  if (start >= total) return const [];
  return start + 1 < total ? [start, start + 1] : [start];
}

/// How many spreads a book of [total] pages makes at [offset].
int spreadCount(int total, int offset) {
  if (total <= 0) return 0;
  final o = offset == 0 ? 0 : 1;
  if (o == 1) return 1 + total ~/ 2;
  return (total + 1) ~/ 2;
}

/// Which spread [page] appears in.
///
/// This is the half that keeps a reading position meaning the same thing:
/// turn spreads on in the middle of a book and you stay on the page you
/// were reading, beside whichever page it shares its spread with.
int spreadOf(int page, int offset, int total) {
  if (total <= 0 || page <= 0) return 0;
  final o = offset == 0 ? 0 : 1;
  if (o == 1) return 1 + (page - 1) ~/ 2;
  return page ~/ 2;
}

/// The page a spread should report as "where you are" — always the first
/// one in reading order, so the position never jumps forward by a page
/// just because two are on screen.
int firstPageOf(int spread, int offset, int total) {
  final pages = pagesInSpread(spread, offset, total);
  return pages.isEmpty ? 0 : pages.first;
}

/// Left-to-right placement of a spread's pages on the screen.
///
/// Reading order and screen order are the same thing in a comic and
/// opposite in manga: right-to-left means the earlier page sits on the
/// RIGHT, which is the whole reason a manga spread looks wrong when it is
/// laid out like a Western one.
List<int> laidOut(List<int> pages, {required bool rtl}) =>
    rtl ? pages.reversed.toList() : List.of(pages);

/// Is there room to show two pages at once?
///
/// A page is taller than it is wide, so two side by side need a landscape
/// window. Below this a spread would be two postage stamps, which is worse
/// than one readable page.
bool fitsSpread(double width, double height) =>
    width > height && width >= 900;
