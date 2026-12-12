#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

my $shop = ShopTest::open_shop(ShopTest::dir());

my %zero = map { $_ => 0 } @ShopTest::PLACES;
is_deeply($shop->counts, \%zero, 'an empty shop counts zero in all seven places');

my $state = 20261212;
sub pick {
    my ($below) = @_;
    $state = ($state * 1103 + 12345) % 0x7fffffff;
    return $state % $below;
}

my (%place, %count);
%count = %zero;
my $donated = 0;
for my $batch (1 .. 60) {
    my @items = $shop->donate(bags => 1, items => [map { { category => 'books', grade => 'good', price => 100 } } 1 .. 10]);
    for my $item (@items) {
        $place{ $item->{id} } = 'donated';
        $count{donated}++;
        $donated++;
    }
}
is_deeply($shop->counts, \%count, 'six hundred donated items are counted');

my $moves = 0;
my ($tries, $refused) = (0, 0);
while ($moves < 1_000 && $tries++ < 20_000) {
    my $id   = 1 + pick($donated);
    my @open = sort keys %{ $ShopTest::MOVES{ $place{$id} } };
    if (!@open) {
        next if $refused++ >= 20;
        is($shop->_move($id, q{sorted})->{code}, q{bad_move}, "item $id has reached its end");
        next;
    }

    my $to = $open[ pick(scalar @open) ];
    ok($shop->_move($id, $to)->{ok}, "move $moves, item $id to $to, is allowed") or last;
    $count{ $place{$id} }--;
    $count{$to}++;
    $place{$id} = $to;
    $moves++;

    next if $moves % 100;
    my $counts = $shop->counts;
    is_deeply($counts, \%count, "the counts are right after $moves moves");
    my $sum = 0;
    $sum += $_ for values %$counts;
    is($sum, $donated, "the counts add up to the items donated after $moves moves");
}

is($moves, 1_000, q{a thousand moves were made});

done_testing;
