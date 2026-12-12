#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

my $shop = ShopTest::open_shop(ShopTest::dir());

for my $from (@ShopTest::PLACES) {
    for my $to (@ShopTest::PLACES) {
        local $ShopTest::NOW = 1_000;
        my $item   = ShopTest::item_at($shop, $from);
        my $before = $shop->item($item->{id});
        is($before->{place}, $from, "an item is brought to $from");

        $ShopTest::NOW = 2_000;
        my $moved = $shop->_move($item->{id}, $to);
        my $after = $shop->item($item->{id});

        if ($ShopTest::MOVES{$from}{$to}) {
            ok($moved->{ok}, "$from to $to is allowed");
            is($moved->{code}, 'ok', "$from to $to answers ok");
            is($moved->{place}, $to, "$from to $to names the new place");
            is($after->{place}, $to, "$from to $to moves the item");
            is($after->{moved}, 2_000, "$from to $to records the time");
            is($shop->code, 'ok', "$from to $to leaves ok as the last code");
        }
        else {
            ok(!$moved->{ok}, "$from to $to is refused");
            is($moved->{code}, 'bad_move', "$from to $to answers bad_move");
            is($moved->{place}, $from, "$from to $to names the place the item is in");
            is_deeply($after, $before, "$from to $to leaves the item as it was");
            is($shop->code, 'bad_move', "$from to $to leaves bad_move as the last code");
        }
    }
}

for my $from (@ShopTest::PLACES) {
    my $item  = ShopTest::item_at($shop, $from);
    my $moved = $shop->_move($item->{id}, 'reduced');
    is($moved->{code}, $from eq 'floor' ? 'ok' : 'bad_move', "reduced from $from");
    is($shop->item($item->{id})->{place}, $from, "reduced keeps an item in $from");
}

my $missing = $shop->_move(999_999, 'sorted');
is($missing->{code}, 'no_item', 'a move of an id that was never given is no_item');
ok(!$missing->{ok}, 'no_item is a refusal');
is($shop->_move('nine', 'sorted')->{code}, 'no_item', 'a move of an id that is not a number is no_item');
is($shop->_move(0, 'sorted')->{code}, 'no_item', 'a move of id 0 is no_item');
is($shop->item(999_999), undef, 'item gives undef for an id that was never given');
is($shop->code, q{no_item}, q{and leaves the last code of a move alone});

my $item = ShopTest::one_item($shop);
ok(!eval { $shop->_move($item->{id}, 'attic'); 1 }, 'a place that is not known croaks');
like($@, qr/'attic' is not a place/, 'the message names the word');
is($shop->item($item->{id})->{place}, 'donated', 'the item stays where it was');

done_testing;
