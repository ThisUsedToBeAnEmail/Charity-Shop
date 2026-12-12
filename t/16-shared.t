#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

ShopTest::watchdog(60);

my $dir  = ShopTest::dir();
my $shop = ShopTest::open_shop($dir);
my $mine = ShopTest::one_item($shop);

pipe(my $read, my $write) or die "pipe: $!";
my $pid = ShopTest::child(sub {
    my $theirs  = ShopTest::open_shop($dir);
    my $seen    = $theirs->item($mine->{id});
    my ($given) = $theirs->donate(bags => 2, items => [{ category => 'coats', grade => 'fair', price => 600 }]);
    my $moved   = $theirs->scan($mine->{tag}, 'sorted', 'child-1');
    syswrite $write, join("\n", $seen->{category}, $given->{id}, $given->{tag}, $moved->{code}, '');
});
close $write;
my ($category, $id, $tag, $code) = map { chomp; $_ } <$read>;
is(ShopTest::reap($pid), 0, 'the other process ended well');

is($category, 'books', 'an item donated here is seen by another process');
is($id, 2, 'the other process is given the next id');
is($code, 'ok', 'and moves an item donated here');

my $theirs = $shop->item(2);
is($theirs->{category}, 'coats', 'a donation made in another process is seen here');
is($theirs->{bags}, 2, 'with all that was given');
is($shop->item($mine->{id})->{place}, 'sorted', 'a move made in another process is seen here');
is_deeply($shop->counts, { map({ $_ => 0 } @ShopTest::PLACES), donated => 1, sorted => 1 }, 'the counts are of both');
ok($shop->_seen('child-1'), 'a scan id seen in another process is seen here');
is($shop->scan($mine->{tag}, 'sorted', 'child-1')->{duplicate}, 1, 'and is a duplicate here');
ok($shop->scan($tag, 'rag', 'parent-1')->{ok}, 'a tag made in another process is good here');

my $second = ShopTest::open_shop($dir);
is_deeply(ShopTest::snapshot($second, 'child-1', 'parent-1'), ShopTest::snapshot($shop, 'child-1', 'parent-1'),
    'a second shop opened in one process is the same shop');
ShopTest::one_item($second);
is($shop->counts->{donated}, 1, 'and what one donates the other counts');
is($second->_sync_count, 1, 'each keeps its own count of syncs');

my $before = ShopTest::snapshot($shop, 'child-1', 'parent-1');
$shop->close;
is_deeply(ShopTest::snapshot($second, 'child-1', 'parent-1'), $before, 'closing one leaves the other open');
$second->close;
my $again = ShopTest::open_shop($dir);
is_deeply(ShopTest::snapshot($again, 'child-1', 'parent-1'), $before, 'and the shop built again from the log is the same');

done_testing;
