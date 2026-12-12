#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

my $shop = ShopTest::open_shop(ShopTest::dir());

sub on_floor {
    my ($price) = @_;
    my $item = ShopTest::one_item($shop, price => $price);
    $shop->_move($item->{id}, $_) for ShopTest::path_to('floor');
    return $item->{id};
}

for my $case ([150, 75], [151, 75], [1, 0], [0, 0], [0xffffffff, 0x7fffffff]) {
    my ($price, $half) = @$case;
    my $id = on_floor($price);

    my $first = $shop->_move($id, 'reduced');
    ok($first->{ok}, "an item of $price pence is reduced");
    is($first->{place}, 'floor', "an item of $price pence stays on the floor");
    my $item = $shop->item($id);
    is($item->{price}, $half, "$price pence is halved to $half");
    is($item->{reduced}, 1, "the item of $price pence is marked reduced");

    my $second = $shop->_move($id, 'reduced');
    is($second->{code}, 'bad_move', "an item of $price pence is reduced once only");
    is_deeply($shop->item($id), $item, "a second reduction leaves the item of $price pence as it was");
}

my $id = on_floor(999);
is($shop->item($id)->{reduced}, 0, 'an item is not reduced until it is scanned so');
$shop->_move($id, 'reduced');
ok($shop->_move($id, 'sold')->{ok}, 'a reduced item sells');
my $sold = $shop->item($id);
is($sold->{price}, 499, 'it sells at the reduced price');
is($sold->{reduced}, 1, 'and keeps its mark');
is($shop->_move($id, 'reduced')->{code}, 'bad_move', 'a sold item is not reduced');

done_testing;
