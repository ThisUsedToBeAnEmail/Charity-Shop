#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

ShopTest::watchdog(150);

my $dir  = ShopTest::dir();
my $shop = ShopTest::open_shop($dir);

my @items;
push @items, $shop->donate(items => [map { { category => 'books', grade => 'good', price => 100 } } 1 .. 100]) for 1 .. 10;
is(scalar @items, 1_000, 'a thousand items are donated');

my @path = qw(sorted priced floor sold);
my @pids = map {
    my $worker = $_;
    ShopTest::child(sub {
        my $own = ShopTest::open_shop($dir);
        for my $item (@items[$worker * 250 .. $worker * 250 + 249]) {
            for my $to (@path) {
                my $scanned = $own->scan($item->{tag}, $to, "w$worker-$item->{id}-$to");
                die "item $item->{id} to $to: $scanned->{code}\n" unless $scanned->{ok} && !$scanned->{duplicate};
            }
        }
    });
} 0 .. 3;
is(ShopTest::reap($_), 0, "worker $_ scanned its 250 items through to sold") for @pids;

my %want = (map({ $_ => 0 } @ShopTest::PLACES), sold => 1_000);
is_deeply($shop->counts, \%want, 'the counts show 1,000 sold');
is($shop->_seen_count, 4_000, 'and 4,000 scans seen');
my @unsold = grep { $shop->item($_)->{place} ne 'sold' } 1 .. 1_000;
is(scalar @unsold, 0, 'every item is sold');

my @contested = $shop->donate(items => [map { { category => 'hats', grade => 'good', price => 50 } } 1 .. 50]);
my @readers;
@pids = map {
    my $worker = $_;
    pipe(my $read, my $write) or die "pipe: $!";
    push @readers, $read;
    my $pid = ShopTest::child(sub {
        close $read;
        my $own = ShopTest::open_shop($dir);
        my ($moved, $duplicate, $refused) = (0, 0, 0);
        for my $item (@contested) {
            my $same = $own->scan($item->{tag}, 'sorted', "same-$item->{id}");
            $same->{duplicate} ? $duplicate++ : $moved++;
            my $each = $own->scan($item->{tag}, 'priced', "each-$worker-$item->{id}");
            $each->{ok} ? $moved++ : $refused++;
        }
        syswrite $write, "$moved $duplicate $refused\n";
    });
    close $write;
    $pid;
} 0 .. 3;
my ($moved, $duplicate, $refused) = (0, 0, 0);
for my $worker (0 .. 3) {
    my ($m, $d, $r) = split ' ', readline $readers[$worker];
    is(ShopTest::reap($pids[$worker]), 0, "worker $worker ended well");
    $moved += $m; $duplicate += $d; $refused += $r;
}
is($moved, 100, 'fifty items scanned by four workers at once make a hundred moves, two each');
is($duplicate, 150, 'the same scan id from the other three is a duplicate');
is($refused, 150, 'and another scan id for the same move is refused');
is($shop->counts->{priced}, 50, 'all fifty are priced');
is($shop->_seen_count, 4_100, 'and each move is seen once');

my $before = ShopTest::snapshot($shop);
$shop->close;
my $again = ShopTest::open_shop($dir);
is_deeply($again->counts, $before->{counts}, 'the log replays to the same counts');
is_deeply(ShopTest::snapshot($again), $before, 'and to the same items');

done_testing;
