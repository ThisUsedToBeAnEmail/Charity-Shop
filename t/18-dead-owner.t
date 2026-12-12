#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Time::HiRes ();
use lib 't/lib';
use ShopTest;

ShopTest::watchdog(60);

my $dir   = ShopTest::dir();
my $shop  = ShopTest::open_shop($dir);
my @items = $shop->donate(items => [map { { category => 'books', grade => 'good', price => 100 } } 1 .. 4]);
$shop->scan($items[0]{tag}, 'sorted', 'before-1');

sub holder {
    pipe(my $ready_read, my $ready_write) or die "pipe: $!";
    pipe(my $wait_read, my $wait_write) or die "pipe: $!";
    my $pid = ShopTest::child(sub {
        close $ready_read;
        close $wait_write;
        my $own = ShopTest::open_shop($dir);
        $own->_hold_lock_and_wait(fileno $ready_write, fileno $wait_read);
    });
    close $ready_write;
    close $wait_read;
    ok(ShopTest::wait_for_byte($ready_read, 10), 'a child holds the lock');
    return ($pid, $wait_write);
}

my ($pid, $release) = holder();
pipe(my $done_read, my $done_write) or die "pipe: $!";
my $waiter = ShopTest::child(sub {
    my $own = ShopTest::open_shop($dir);
    my $scanned = $own->scan($items[1]{tag}, 'sorted', 'waiter-1');
    syswrite $done_write, $scanned->{ok} ? '1' : '0';
});
close $done_write;
ok(!ShopTest::wait_for_byte($done_read, 0.5), 'another process waits while the holder lives');
syswrite $release, q{x};
ok(ShopTest::wait_for_byte($done_read, 10), q{and goes on when the holder lets go});
is(ShopTest::reap($waiter), 0, 'the process that waited ended well');
is(ShopTest::reap($pid), 0, 'and so did the holder');
is($shop->item(2)->{place}, 'sorted', 'its scan was made');
is($shop->_generation, 0, 'a lock let go is not taken over');

($pid, $release) = holder();
kill 'KILL', $pid;
is(ShopTest::reap($pid) & 127, 9, 'the holder is killed while it holds the lock');

my $start   = Time::HiRes::time();
my $scanned = $shop->scan($items[2]{tag}, 'sorted', 'after-1');
my $took    = Time::HiRes::time() - $start;
ok($scanned->{ok}, 'the next scan is a yes');
cmp_ok($took, '<', 1, sprintf 'and takes the lock over within a second (%.3f s)', $took);
is($shop->_generation, 1, 'the takeover raises the generation');
ok($shop->scan($items[3]{tag}, 'rag', 'after-2')->{ok}, 'and the shop carries on');
is($shop->_generation, 1, 'with no further takeover');

my @scan_ids = qw(before-1 waiter-1 after-1 after-2);
my $live = ShopTest::snapshot($shop, @scan_ids);
is_deeply($live->{counts}, { map({ $_ => 0 } @ShopTest::PLACES), sorted => 3, rag => 1 }, 'no move was lost');

($pid, $release) = holder();
kill 'KILL', $pid;
ShopTest::reap($pid);
my $path = $shop->_log_path;
my $good = -s $path;
open my $log, '>>:raw', $path or die "$path: $!";
print {$log} substr ShopTest::donate_record(5, 1_000, 1, 'torn', 'torn', 1), 0, 20;
close $log;
is(-s $path, $good + 20, 'a holder may die part way through an append');
is_deeply(ShopTest::snapshot($shop, @scan_ids), $live, 'the next process finds the shop as the log has it');
is($shop->_generation, 2, 'after a second takeover');
is(-s $path, $good, 'and the half record is cut off');
my ($next) = $shop->donate(items => [{ category => 'hats', grade => 'good', price => 5 }]);
is($next->{id}, 5, 'the next donation is given the next id');

my $with = ShopTest::snapshot($shop, @scan_ids);
$shop->close;
my $again = ShopTest::open_shop($dir);
is_deeply(ShopTest::snapshot($again, @scan_ids), $with, 'the state matches a replay of the log');

done_testing;
