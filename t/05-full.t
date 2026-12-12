#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

my $shop = ShopTest::open_shop(ShopTest::dir());

sub batch {
    my ($size) = @_;
    return $shop->donate(items => [map { { category => 'books', grade => 'good', price => 100 } } 1 .. $size]);
}

my $given = 0;
$given += scalar(my @batch = batch(8_192)) for 1 .. 7;
my @last = batch(8_191);
$given += @last;
is($given, 65_535, 'the shop takes 65,535 items');
is($last[-1]{id}, 65_535, 'the ids run on from 1');

my $size = -s $shop->_log_path;
is(scalar(my @two = batch(2)), 0, 'two items are refused when there is room for one');
is($shop->code, 'full', 'the refusal is full');
is($shop->counts->{donated}, 65_535, 'a refused donation adds nothing');
is(-s $shop->_log_path, $size, 'and writes nothing to the log');

my @one = batch(1);
is($one[0]{id}, 65_536, 'the 65,536th item is taken');
is($shop->code, 'ok', 'and the last code is ok again');

is(scalar(my @over = batch(1)), 0, 'the 65,537th item is refused');
is($shop->code, 'full', 'with full');
is($shop->counts->{donated}, 65_536, 'the shop holds 65,536 items');
is($shop->item(65_536)->{place}, 'donated', 'the last item is there');
is($shop->item(65_537), undef, 'and there is none after it');

ok($shop->_move(65_536, 'sorted')->{ok}, 'a full shop still moves its items');

done_testing;
