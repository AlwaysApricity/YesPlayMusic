// Abstract covers borrowed from the Storay app. A book without artwork
// gets one of these, picked by a hash of its id so it stays the same
// between launches.

const bookCovers = <String>[
  'assets/books/covers/CoverArcs.jpg',
  'assets/books/covers/CoverAstrolabe.jpg',
  'assets/books/covers/CoverBeachParasol.jpg',
  'assets/books/covers/CoverBeacon.jpg',
  'assets/books/covers/CoverBridge.jpg',
  'assets/books/covers/CoverChandelier.jpg',
  'assets/books/covers/CoverClothesline.jpg',
  'assets/books/covers/CoverCrescent.jpg',
  'assets/books/covers/CoverDomes.jpg',
  'assets/books/covers/CoverDunes.jpg',
  'assets/books/covers/CoverEnamelKettle.jpg',
  'assets/books/covers/CoverEveningRoofs.jpg',
  'assets/books/covers/CoverFern.jpg',
  'assets/books/covers/CoverFlight.jpg',
  'assets/books/covers/CoverFox.jpg',
  'assets/books/covers/CoverGinkgo.jpg',
  'assets/books/covers/CoverHillPath.jpg',
  'assets/books/covers/CoverIcePalace.jpg',
  'assets/books/covers/CoverKoi.jpg',
  'assets/books/covers/CoverLemonBowl.jpg',
  'assets/books/covers/CoverMagnolia.jpg',
  'assets/books/covers/CoverMoons.jpg',
  'assets/books/covers/CoverNautilus.jpg',
  'assets/books/covers/CoverOrchid.jpg',
  'assets/books/covers/CoverPeacock.jpg',
  'assets/books/covers/CoverPear.jpg',
  'assets/books/covers/CoverPine.jpg',
  'assets/books/covers/CoverPomegranate.jpg',
  'assets/books/covers/CoverRainStreet.jpg',
  'assets/books/covers/CoverReedBoat.jpg',
  'assets/books/covers/CoverRibbon.jpg',
  'assets/books/covers/CoverSail.jpg',
  'assets/books/covers/CoverSeedpods.jpg',
  'assets/books/covers/CoverStars.jpg',
  'assets/books/covers/CoverStitch.jpg',
  'assets/books/covers/CoverStreetBicycle.jpg',
  'assets/books/covers/CoverSun.jpg',
  'assets/books/covers/CoverSwallow.jpg',
  'assets/books/covers/CoverTrain.jpg',
  'assets/books/covers/CoverVillage.jpg',
  'assets/books/covers/CoverWindowCat.jpg',
];

/// FNV-1a over the id: stable across runs and platforms, unlike String.hashCode.
String bookCoverAsset(String bookId) {
  var hash = 0x811C9DC5;
  for (final unit in bookId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return bookCovers[hash % bookCovers.length];
}
