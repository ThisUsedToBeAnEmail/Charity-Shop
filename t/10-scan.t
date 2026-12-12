#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

my $shop = ShopTest::open_shop(ShopTest::dir());
my $item = ShopTest::one_item($shop);
my $size = sub { -s $shop->_log_path };

my $first = $shop->scan($item->{tag}, 'sorted', 'till1-000017');
is_deeply($first, { ok => 1, code => 'ok', duplicate => 0, id => $item->{id}, place => 'sorted' },
    'a scan moves the item and says so');
ok($shop->_seen('till1-000017'), 'the scan id is now seen');
is($shop->_seen_count, 1, 'and is the only one');

my ($bytes, $syncs) = ($size->(), $shop->_sync_count);
local $ShopTest::NOW = 2_000;
my $again = $shop->scan($item->{tag}, 'sorted', 'till1-000017');
is_deeply($again, { ok => 1, code => 'ok', duplicate => 1, id => $item->{id}, place => 'sorted' },
    'the same scan id a second time is ok and a duplicate');
is($shop->item($item->{id})->{moved}, 1_000, 'a duplicate leaves the item as it was');
is($size->(), $bytes, 'a duplicate writes nothing to the log');
is($shop->_sync_count, $syncs, 'and syncs nothing');
is($shop->_seen_count, 1, 'and is counted once');
is($shop->code, 'ok', 'the last code after a duplicate is ok');

my $second = $shop->scan($item->{tag}, 'sorted', 'till1-000018');
is_deeply($second, { ok => 0, code => 'bad_move', duplicate => 0, id => $item->{id}, place => 'sorted' },
    'a second scan id for the same move is bad_move');
ok(!$shop->_seen('till1-000018'), 'a refused scan id is not kept');
is($size->(), $bytes, 'a refused scan writes nothing to the log');
ok($shop->scan($item->{tag}, 'priced', 'till1-000018')->{ok}, 'and may be sent again with a move that is allowed');

$shop->scan($item->{tag}, 'floor', 'till1-000019');
$shop->scan($item->{tag}, 'sold', 'till1-000020');
is($shop->item($item->{id})->{place}, 'sold', 'the item is scanned through to sold');
my $late = $shop->scan($item->{tag}, 'sorted', 'till1-000017');
ok($late->{ok} && $late->{duplicate}, 'a duplicate is ok even when its move would now be refused');
is($late->{place}, 'sold', 'and names the place the item is in');
is($shop->item($item->{id})->{place}, 'sold', 'and the item stays sold');
is($shop->scan($item->{tag}, 'sold', 'till1-000021')->{code}, 'bad_move', 'no item is sold twice');

my $other = ShopTest::one_item($shop);
my $reused = $shop->scan($other->{tag}, 'sorted', 'till1-000017');
ok($reused->{duplicate}, 'a scan id seen before counts once, whichever tag it comes with');
is($shop->item($other->{id})->{place}, 'donated', 'and moves nothing');

my $stranger = Charity::Shop->open(dir => ShopTest::dir(), key => 'another key of thirty-two bytes!!', clock => sub { 1 });
my ($theirs) = $stranger->donate(items => [{ category => 'books', grade => 'good', price => 150 }]);
is($theirs->{id}, $item->{id}, 'another shop gives its first item the same id');
my $forged = $shop->scan($theirs->{tag}, 'rag', 'till1-000030');
is_deeply($forged, { ok => 0, code => 'bad_tag', duplicate => 0 }, 'a tag made with another key is bad_tag');
ok(!$shop->_seen('till1-000030'), 'and its scan id is not kept');
is($shop->scan($item->{tag}, 'sold', 'till1-000017')->{duplicate}, 1, 'a duplicate needs a good tag first');
is($shop->scan($theirs->{tag}, 'sold', 'till1-000017')->{code}, 'bad_tag', 'a forged tag with a seen scan id is still bad_tag');

my $reduced = ShopTest::one_item($shop, price => 301);
$shop->scan($reduced->{tag}, $_, "floor-$_") for qw(sorted steamed priced floor);
ok($shop->scan($reduced->{tag}, 'reduced', 'floor-reduced')->{ok}, 'a scan reduces an item on the floor');
is($shop->scan($reduced->{tag}, 'reduced', 'floor-reduced')->{duplicate}, 1, 'the same reduction twice is a duplicate');
is($shop->item($reduced->{id})->{price}, 150, 'and the price is halved once');

for my $case (['', 'an empty scan id'], ['x' x 256, 'a scan id of 256 bytes'], [undef, 'no scan id']) {
    ok(!eval { $shop->scan($other->{tag}, 'sorted', $case->[0]); 1 }, "$case->[1] croaks");
    like($@, qr/a scan id is/, "and the message for $case->[1] says what is wanted");
}
ok($shop->scan($other->{tag}, 'sorted', 'x' x 255)->{ok}, 'a scan id of 255 bytes is taken');
ok($shop->_seen('x' x 255), 'and seen');
ok(!$shop->_seen('x' x 254), 'and is not the one a byte shorter');
ok(!eval { $shop->scan($other->{tag}, 'attic', 'x-1'); 1 }, 'a scan to a place that is not known croaks');
ok($shop->scan($other->{tag}, 'rag', "till-\x{263a}")->{ok}, 'a scan id may hold any characters');
ok($shop->_seen("till-\x{263a}"), 'and is seen by the same characters');

ok(!$shop->can(q{move}), q{move is not part of the surface});
is_deeply([Charity::Shop->places], \@ShopTest::PLACES, q{the places are named in order});
is_deeply([Charity::Shop->scans], \@ShopTest::SCANS, q{the scan names are the places and reduced});
is_deeply([sort keys %{ $shop->counts }], [sort Charity::Shop->places], q{and the counts are of those places});

done_testing;
