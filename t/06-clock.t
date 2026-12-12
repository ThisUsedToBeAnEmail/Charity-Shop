#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

my $dir = ShopTest::dir();
my ($now, $calls) = (5_000, 0);
my $shop = Charity::Shop->open(dir => $dir, key => $ShopTest::KEY, clock => sub { $calls++; $now });

my ($item) = $shop->donate(items => [{ category => 'coats', grade => 'fair', price => 600 }]);
is($calls, 1, 'a donation asks the clock once');
is($item->{donated}, 5_000, 'a donation is given the time');
is($item->{moved}, 5_000, 'and its last move is the donation');

$now = 5_060;
$shop->_move($item->{id}, 'sorted');
is($calls, 2, 'a move asks the clock once');
my $sorted = $shop->item($item->{id});
is($sorted->{moved}, 5_060, 'the time of a move is stored');
is($sorted->{donated}, 5_000, 'the time of the donation is kept');
is($calls, 2, 'reading an item does not ask the clock');
$shop->counts;
is($calls, 2, 'nor do the counts');

$now = 5_120;
$shop->_move($item->{id}, 'floor');
is($calls, 3, 'a refused move asks the clock once');
is($shop->item($item->{id})->{moved}, 5_060, 'and leaves the time of the last move alone');

$now = 5_180;
my $scanned = $shop->scan($item->{tag}, 'priced', 'clock-1');
ok($scanned->{ok}, 'a scan moves the item');
is($calls, 4, 'a scan asks the clock once');
is($shop->item($item->{id})->{moved}, 5_180, 'and its time is stored');

for my $case ([1.5, 'a fraction'], [-1, 'a negative number'], [undef, 'undef'], ['soon', 'a word'],
              [9**9**9, 'infinity'], [-9**9**9, 'minus infinity'], [[], 'a reference']) {
    my ($value, $name) = @$case;
    $now = $value;
    my $before = $shop->item($item->{id});
    ok(!eval { $shop->_move($item->{id}, 'floor'); 1 }, "a clock that returns $name croaks");
    like($@, qr/the clock must return a whole number of seconds/, "the message for $name says what is wanted");
    is_deeply($shop->item($item->{id}), $before, "the item is as it was after $name");
    ok(!eval { $shop->donate(items => [{ category => 'a', grade => 'b', price => 1 }]); 1 }, "a donation croaks on $name too");
}

$now = '5240';
ok($shop->_move($item->{id}, 'floor')->{ok}, 'a clock may return its number as a string');
is($shop->item($item->{id})->{moved}, 5_240, 'and the number is stored');

$now = 0;
my ($early) = $shop->donate(items => [{ category => 'a', grade => 'b', price => 1 }]);
is($early->{donated}, 0, 'a clock may return zero');

my $broken = Charity::Shop->open(dir => ShopTest::dir(), key => $ShopTest::KEY, clock => sub { die "the clock stopped\n" });
ok(!eval { $broken->donate(items => [{ category => 'a', grade => 'b', price => 1 }]); 1 }, 'a clock that dies stops the operation');
is($@, "the clock stopped\n", 'with its own message');
is($broken->counts->{donated}, 0, 'and nothing is donated');

ok(!eval { Charity::Shop->open(dir => ShopTest::dir(), key => $ShopTest::KEY, clock => 'noon'); 1 }, 'a clock that is not code croaks');
like($@, qr/the clock must be a code reference/, 'and says so');

my $wall = Charity::Shop->open(dir => ShopTest::dir(), key => $ShopTest::KEY);
my $start = time;
my ($timed) = $wall->donate(items => [{ category => 'a', grade => 'b', price => 1 }]);
cmp_ok($timed->{donated}, '>=', $start, 'with no clock the time is the machine\'s');
cmp_ok($timed->{donated}, '<=', time, 'and no later than now');

done_testing;
