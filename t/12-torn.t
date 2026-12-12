#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

my @scan_ids = ('torn-1', 'torn-2', 'torn-last');

my %last = (
    'one donation' => sub {
        my ($shop) = @_;
        $shop->donate(items => [{ category => 'books', grade => 'good', price => 150 }]);
    },
    'a donation of three items' => sub {
        my ($shop) = @_;
        $shop->donate(bags => 2, items => [map { { category => 'coats', grade => 'fair', price => 600 + $_ } } 1 .. 3]);
    },
    'a scan' => sub {
        my ($shop, $item) = @_;
        $shop->scan($item->{tag}, 'priced', 'torn-last');
    },
    'a move' => sub {
        my ($shop, $item) = @_;
        $shop->_move($item->{id}, 'priced');
    },
);

for my $name (sort keys %last) {
    my $dir  = ShopTest::dir();
    my $shop = ShopTest::open_shop($dir);
    my @items = $shop->donate(items => [map { { category => 'books', grade => 'good', price => 100 } } 1 .. 2]);
    $shop->scan($items[0]{tag}, 'sorted', 'torn-1');
    $shop->scan($items[1]{tag}, 'rag', 'torn-2');

    my $before = ShopTest::snapshot($shop, @scan_ids);
    my $good   = -s $shop->_log_path;
    $last{$name}->($shop, $items[0]);
    my $after  = ShopTest::snapshot($shop, @scan_ids);
    my $log    = ShopTest::slurp($shop->_log_path);
    $shop->close;
    isnt(length $log, $good, "$name adds to the log");

    my $wrong = 0;
    for my $cut ($good .. length($log) - 1) {
        my $copy = ShopTest::dir();
        ShopTest::spew("$copy/shop.log", substr $log, 0, $cut);
        my $torn = ShopTest::open_shop($copy);
        my $ok   = 1;
        $ok &&= is_deeply(ShopTest::snapshot($torn, @scan_ids), $before, "$name cut at byte $cut opens to the state before it");
        $ok &&= is(-s "$copy/shop.log", $good, "$name cut at byte $cut is cut back to the last good record");

        my ($new) = $torn->donate(items => [{ category => 'hats', grade => 'good', price => 5 }]);
        my $with  = ShopTest::snapshot($torn, @scan_ids);
        $torn->close;
        $ok &&= is(substr(ShopTest::slurp("$copy/shop.log"), 0, $good), substr($log, 0, $good),
            "$name cut at byte $cut keeps every record before it");
        my $reopened = ShopTest::open_shop($copy);
        $ok &&= is_deeply(ShopTest::snapshot($reopened, @scan_ids), $with, "$name cut at byte $cut takes the next append after the last good record");
        $ok &&= is($new->{id}, @{ $before->{items} } + 1, "$name cut at byte $cut gives the next item the next id");
        $reopened->close;
        last if !$ok && ++$wrong >= 3;
    }

    my $copy = ShopTest::dir();
    ShopTest::spew("$copy/shop.log", $log);
    my $whole = ShopTest::open_shop($copy);
    is_deeply(ShopTest::snapshot($whole, @scan_ids), $after, "$name whole opens to the state after it");
    is(-s "$copy/shop.log", length $log, "$name whole is not cut");

    my $padded = ShopTest::dir();
    ShopTest::spew("$padded/shop.log", $log . ("\0" x 64));
    my $zeros = ShopTest::open_shop($padded);
    is_deeply(ShopTest::snapshot($zeros, @scan_ids), $after, "$name followed by zeros opens to the state after it");
    is(-s "$padded/shop.log", length $log, "and the zeros after $name are cut off");
}

done_testing;
