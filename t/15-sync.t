#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

my $shop = ShopTest::open_shop(ShopTest::dir());
my $path = $shop->_log_path;
like($path, qr{/shop\.log\z}, 'the log is shop.log in the directory');
is($shop->_sync_count, 0, 'a shop just opened has synced no append');
is(ShopTest::slurp($path), $ShopTest::HEADER, 'and its log is the header alone');

my ($item) = $shop->donate(bags => 3, items => [{ category => 'books', grade => 'good', price => 150 }]);
is($shop->_sync_count, 1, 'a donation is one sync');
is(ShopTest::slurp($path), $ShopTest::HEADER . ShopTest::donate_record(1, 1_000, 3, 'books', 'good', 150),
    'a donation of one item is one DONATE record, byte for byte');

my $size = -s $path;
$ShopTest::NOW = 1_060;
ok($shop->scan($item->{tag}, 'sorted', 'till1-000017')->{ok}, 'a scan that is a yes');
is($shop->_sync_count, 2, 'is one sync');
is(substr(ShopTest::slurp($path), $size),
    ShopTest::group_record(2) . ShopTest::seen_record(1_060, 'till1-000017') . ShopTest::move_record(1, 1_060, 1, 2, 0, 150),
    'and one append: a group of SCAN_SEEN and MOVE, byte for byte');

$size = -s $path;
$shop->scan($item->{tag}, 'sorted', 'till1-000017');
is($shop->_sync_count, 2, 'a duplicate is no sync');
$shop->scan($item->{tag}, 'sold', 'till1-000018');
is($shop->_sync_count, 2, 'a refused scan is no sync');
$shop->scan('CS1-1-00000000000000000000000000000000', 'steamed', 'till1-000019');
is($shop->_sync_count, 2, 'a forged tag is no sync');
is(-s $path, $size, 'and none of the three wrote to the log');

$ShopTest::NOW = 1_120;
my @three = $shop->donate(items => [map { { category => 'coats', grade => 'fair', price => 600 + $_ } } 1 .. 3]);
is($shop->_sync_count, 3, 'a donation of three items is one sync');
is(substr(ShopTest::slurp($path), $size),
    ShopTest::group_record(3) . join('', map { ShopTest::donate_record(1 + $_, 1_120, 1, 'coats', 'fair', 600 + $_) } 1 .. 3),
    'and one append: a group of three DONATE records, byte for byte');

$size = -s $path;
$shop->_move(1, $_) for qw(priced floor);
$ShopTest::NOW = 1_180;
ok($shop->scan($item->{tag}, 'reduced', 'till1-000020')->{ok}, 'a reduction that is a yes');
is(substr(ShopTest::slurp($path), $size),
    ShopTest::move_record(1, 1_120, 2, 4, 0, 150) . ShopTest::move_record(1, 1_120, 4, 5, 0, 150)
    . ShopTest::group_record(2) . ShopTest::seen_record(1_180, 'till1-000020') . ShopTest::move_record(1, 1_180, 5, 5, 1, 75),
    'writes the flag and the price after it into its MOVE record');
is($shop->_sync_count, 6, 'and every yes so far was one sync');

my $yes = 0;
my $before = $shop->_sync_count;
for my $round (1 .. 20) {
    my $scanned = $shop->scan($three[ $round % 3 ]{tag}, (qw(sorted priced floor sold rag))[ $round % 5 ], "round-$round");
    $yes++ if $scanned->{ok} && !$scanned->{duplicate};
}
cmp_ok($yes, '>', 3, "a mixed run of twenty scans had $yes that were a yes");
is($shop->_sync_count - $before, $yes, 'and as many syncs');

done_testing;
