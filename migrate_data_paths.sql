-- AlbumDrop Migration: Strip legacy 'data/' prefix from fileLoc and thumbLoc
-- This makes stored locations relative to DATA_ROOT (e.g. 'images/foo.jpg' and 'thumbs/thumbfoo.jpg')

UPDATE `images`
SET `fileLoc` = SUBSTRING(`fileLoc`, 6)
WHERE `fileLoc` LIKE 'data/%';

UPDATE `images`
SET `thumbLoc` = SUBSTRING(`thumbLoc`, 6)
WHERE `thumbLoc` LIKE 'data/%';
