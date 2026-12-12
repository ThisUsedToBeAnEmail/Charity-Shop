#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

ShopTest::watchdog(60);

my $dir   = ShopTest::dir();
my $shop  = ShopTest::open_shop($dir);
my $item  = ShopTest::one_item($shop);
my $path  = $shop->_log_path;

sub killed_after_append {
    my ($work) = @_;
    my $size = -s $path;
    pipe(my $ready_read, my $ready_write) or die "pipe: $!";
    pipe(my $wait_read, my $wait_write) or die "pipe: $!";
    my $pid = ShopTest::child(sub {
        close $ready_read;
        close $wait_write;
        my $own = ShopTest::open_shop($dir);
        $own->_stop_after_append(fileno $ready_write, fileno $wait_read);
        $work->($own);
    });
    close $ready_write;
    close $wait_read;
    ok(ShopTest::wait_for_byte($ready_read, 10), 'a child stops with its record on disk');
    cmp_ok(-s $path, '>', $size, 'the log has grown');
    kill 'KILL', $pid;
    is(ShopTest::reap($pid) & 127, 9, 'and the child is killed before it changes the store');
    return;
}

killed_after_append(sub { $_[0]->scan($item->{tag}, 'sorted', 'mid-1') });
my $next = $shop->scan($item->{tag}, 'priced', 'mid-2');
ok($next->{ok}, 'the next scan finds the move applied and makes the one after it');
is($shop->_generation, 1, 'having taken the lock over');
my $found = $shop->item($item->{id});
is($found->{place}, 'priced', 'the item is where both scans put it');
ok($shop->_seen('mid-1'), 'the scan id of the killed scan is seen');
my $sent_again = $shop->scan($item->{tag}, 'sorted', 'mid-1');
ok($sent_again->{ok} && $sent_again->{duplicate}, 'so the device that sends it again is told it counted once');
is_deeply($shop->counts, { map({ $_ => 0 } @ShopTest::PLACES), priced => 1 }, 'the item is counted in one place');

killed_after_append(sub {
    $_[0]->donate(bags => 2, items => [map { { category => 'coats', grade => 'fair', price => 600 + $_ } } 1 .. 3]);
});
is($shop->counts->{donated}, 3, 'a donation killed after its append is found whole');
is($shop->_generation, 2, 'after another takeover');
is_deeply([map { $shop->item($_)->{price} } 2 .. 4], [601, 602, 603], 'with each of its items');
my ($after) = $shop->donate(items => [{ category => 'hats', grade => 'good', price => 5 }]);
is($after->{id}, 5, 'and the next donation is given the next id');

my @scan_ids = qw(mid-1 mid-2);
my $live = ShopTest::snapshot($shop, @scan_ids);
$shop->close;
my $again = ShopTest::open_shop($dir);
is_deeply(ShopTest::snapshot($again, @scan_ids), $live, 'the state matches a replay of the log');

done_testing;
