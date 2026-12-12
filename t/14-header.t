#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

sub opens {
    my ($bytes) = @_;
    my $dir = ShopTest::dir();
    ShopTest::spew("$dir/shop.log", $bytes);
    my $shop = eval { ShopTest::open_shop($dir) };
    return ($shop, $@, "$dir/shop.log");
}

my %wrong = (
    'another word'            => "NOTALOG\1",
    'a later format'          => "CSLOG\0\0\2",
    'a header and a half'     => "CSLOG\0\1\1",
    'five bytes of something' => 'hello',
    'a text file'             => "these are the takings for Tuesday\n",
);
for my $name (sort keys %wrong) {
    my ($shop, $error, $path) = opens($wrong{$name});
    ok(!$shop, "a log that begins with $name croaks");
    like($error, qr/\Q$path\E: is not a shop log/, "and the message for $name names the file");
    is(ShopTest::slurp($path), $wrong{$name}, "and the file with $name is left as it was");
}

for my $short ('', 'C', 'CSLOG', "CSLOG\0\0") {
    my ($shop, $error, $path) = opens($short);
    ok($shop, 'a log cut short inside its header opens, ' . length($short) . ' bytes') or diag $error;
    is(ShopTest::slurp($path), $ShopTest::HEADER, 'and is given its header');
    is_deeply($shop->counts, { map { $_ => 0 } @ShopTest::PLACES }, 'and is an empty shop');
}

my $donate = ShopTest::donate_record(1, 1_000, 1, 'books', 'good', 150);
my %bad = (
    'a move of an item that was never donated' => ShopTest::move_record(7, 1_000, 1, 2, 0, 150),
    'a move from a place the item is not in'   => $donate . ShopTest::move_record(1, 1_000, 2, 3, 0, 150),
    'a move to a place that has no number'     => $donate . ShopTest::move_record(1, 1_000, 1, 9, 0, 150),
    'a donation out of turn'                   => ShopTest::donate_record(2, 1_000, 1, 'books', 'good', 150),
    'a donation with no category'              => ShopTest::donate_record(1, 1_000, 1, '', 'good', 150),
    'a donation with a long grade'             => ShopTest::donate_record(1, 1_000, 1, 'books', 'g' x 32, 150),
    'a record of a type that is not known'     => $donate . ShopTest::record(9, 'later'),
    'a move with a byte too many'              => $donate . ShopTest::record(2, pack('Q< Q< C C C V C', 1, 1_000, 1, 2, 0, 150, 0)),
    'a group inside a group'                   => ShopTest::group_record(2) . ShopTest::group_record(1) . $donate,
);
for my $name (sort keys %bad) {
    my $bytes = $ShopTest::HEADER . $bad{$name};
    my ($shop, $error, $path) = opens($bytes);
    ok(!$shop, "a log that holds $name croaks");
    like($error, qr/\Q$path\E: the record at offset \d+ does not replay/, "and the message for $name names the file and the offset");
    is(ShopTest::slurp($path), $bytes, "and the log with $name is left whole");
}

my ($shop, $error, $path) = opens($ShopTest::HEADER . $donate . ShopTest::group_record(2)
    . ShopTest::seen_record(1_001, 'by-hand') . ShopTest::move_record(1, 1_001, 1, 2, 0, 150));
ok($shop, 'a log written by hand to the contract opens') or diag $error;
is($shop->item(1)->{place}, 'sorted', 'and its move is applied');
is($shop->item(1)->{moved}, 1_001, 'at the time it gives');
ok($shop->_seen('by-hand'), 'and its scan id is seen');

done_testing;
