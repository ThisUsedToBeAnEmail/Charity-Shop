#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

my $dir  = ShopTest::dir();
my $shop = ShopTest::open_shop($dir);

my $state = 4711;
sub pick {
    my ($below) = @_;
    $state = ($state * 1103 + 12345) % 0x7fffffff;
    return $state % $below;
}

my (@tags, %place, @scan_ids);
my @grades = qw(good fair worn);
for my $step (1 .. 500) {
    $ShopTest::NOW += pick(90);
    if (!@tags || pick(4) == 0) {
        my @items = $shop->donate(
            bags  => 1 + pick(3),
            items => [map { { category => "rail-" . pick(12), grade => $grades[ pick(3) ], price => pick(2_000) } } 0 .. pick(4)],
        );
        for my $item (@items) {
            push @tags, $item->{tag};
            $place{ $item->{tag} } = 'donated';
        }
        next;
    }
    my $tag     = $tags[ pick(scalar @tags) ];
    my @to      = (sort(keys %{ $ShopTest::MOVES{ $place{$tag} } }), 'reduced', 'sold');
    my $to      = $to[ pick(scalar @to) ];
    my $scan_id = pick(10) == 0 && @scan_ids ? $scan_ids[ pick(scalar @scan_ids) ] : "dev-$step";
    my $scanned = $shop->scan($tag, $to, $scan_id);
    next unless $scanned->{ok} && !$scanned->{duplicate};
    push @scan_ids, $scan_id;
    $place{$tag} = $scanned->{place};
}

my $before = ShopTest::snapshot($shop, @scan_ids, 'never-sent');
my $log    = ShopTest::slurp($shop->_log_path);
my $items  = @{ $before->{items} };
cmp_ok($items, '>', 100, "the run donated $items items");
cmp_ok($before->{count}, '>', 100, "and made $before->{count} moves by scan");
is($before->{count}, scalar(@scan_ids), 'each scan that moved an item is seen once');
ok(!$before->{seen}{'never-sent'}, 'a scan id that was never sent is not seen');
is(substr($log, 0, 8), $ShopTest::HEADER, 'the log begins with its header');

$shop->close;
ok(!eval { $shop->counts; 1 }, 'a closed shop croaks');
like($@, qr/the shop is closed/, 'and says it is closed');

my $again = ShopTest::open_shop($dir);
my $after = ShopTest::snapshot($again, @scan_ids, 'never-sent');
is_deeply($after->{counts}, $before->{counts}, 'the counts are the same after a replay');
is_deeply($after->{items}, $before->{items}, 'every item is the same after a replay');
is_deeply($after->{seen}, $before->{seen}, 'the seen set is the same after a replay');
is($after->{count}, $before->{count}, 'and holds as many scan ids');
is($after->{beyond}, undef, 'there is no item past the last');
is(ShopTest::slurp($again->_log_path), $log, 'a replay leaves the log as it was');

my ($next) = $again->donate(items => [{ category => 'books', grade => 'good', price => 1 }]);
is($next->{id}, $items + 1, 'the id counter carries on from the log');
is($again->scan($tags[0], 'rag', $scan_ids[0])->{duplicate}, 1, 'a scan id from before the replay is still a duplicate');

ok(!eval { ShopTest::open_shop("$dir/not-there"); 1 }, 'a directory that is not there croaks');
like($@, qr{\Q$dir/not-there\E}, 'and the message names it');
ok(!eval { Charity::Shop->open(key => $ShopTest::KEY); 1 }, 'open with no dir croaks');
like($@, qr/a dir is needed/, 'and says a dir is needed');
ok(!eval { ShopTest::open_shop($dir, colour => 'red'); 1 }, 'an option that is not known croaks');

done_testing;
