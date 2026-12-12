#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

is(Charity::Shop::_crc32('123456789'), 0xCBF43926, 'the CRC-32 check value');
is(Charity::Shop::_crc32(''), 0, 'the CRC-32 of nothing');
is(Charity::Shop::_crc32('The quick brown fox jumps over the lazy dog'), 0x414FA339, 'the CRC-32 of a sentence');

my @scan_ids = map { "crc-$_" } 1 .. 6;
my $dir      = ShopTest::dir();
my $shop     = ShopTest::open_shop($dir);

my (@ends, @states);
my $mark = sub {
    push @ends, -s $shop->_log_path;
    push @states, ShopTest::snapshot($shop, @scan_ids);
};
$mark->();
my ($item) = $shop->donate(items => [{ category => 'books', grade => 'good', price => 150 }]);
$mark->();
$shop->scan($item->{tag}, 'sorted', 'crc-1');
$mark->();
my @more = $shop->donate(items => [map { { category => 'coats', grade => 'fair', price => 600 } } 1 .. 3]);
$mark->();
$shop->_move($more[0]{id}, 'rag');
$mark->();
$shop->scan($item->{tag}, 'priced', 'crc-2');
$mark->();
$shop->scan($more[1]{tag}, 'sorted', 'crc-3');
$mark->();
my $log = ShopTest::slurp($shop->_log_path);
$shop->close;

my @names = ('the first donation', 'the first scan', 'the donation of three', 'the move', 'the second scan', 'the last scan');
for my $step (0 .. $#names) {
    my ($from, $to) = @ends[$step, $step + 1];
    my %flip = (
        'its first byte'  => $from,
        'its CRC'         => $from + 5,
        'its type'        => $from + 8,
        'a middle byte'   => int(($from + $to) / 2),
        'its last byte'   => $to - 1,
    );
    for my $where (sort keys %flip) {
        my $bytes = $log;
        substr($bytes, $flip{$where}, 1) = chr(ord(substr $bytes, $flip{$where}, 1) ^ 0x10);
        my $copy = ShopTest::dir();
        ShopTest::spew("$copy/shop.log", $bytes);
        my $opened = ShopTest::open_shop($copy);
        is_deeply(ShopTest::snapshot($opened, @scan_ids), $states[$step], "a flip of $where in $names[$step] stops the replay there");
        is(-s "$copy/shop.log", $from, "and the log is cut at $names[$step]");
    }
}

done_testing;
