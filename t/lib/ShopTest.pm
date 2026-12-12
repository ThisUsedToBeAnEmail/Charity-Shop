package ShopTest;

use 5.010;
use strict;
use warnings;

use File::Temp ();
use POSIX ();
use Charity::Shop;

our ($KEY, $NOW, $HEADER, @PLACES, @SCANS, %MOVES);

BEGIN {
    $KEY    = 'a key of thirty-two bytes or more, for tests';
    $NOW    = 1_000;
    $HEADER = "CSLOG\0\0\1";
    @PLACES = qw(donated sorted steamed priced floor sold rag);
    @SCANS  = (@PLACES, 'reduced');
    %MOVES  = (
        donated => { sorted => 'sorted', rag => 'rag' },
        sorted  => { steamed => 'steamed', priced => 'priced', rag => 'rag' },
        steamed => { priced => 'priced', rag => 'rag' },
        priced  => { floor => 'floor', rag => 'rag' },
        floor   => { sold => 'sold', rag => 'rag' },
        sold    => {},
        rag     => {},
    );
}

sub dir {
    return File::Temp::tempdir('charity-shop-XXXXXX', TMPDIR => 1, CLEANUP => 1);
}

sub open_shop {
    my ($dir, %more) = @_;
    return Charity::Shop->open(dir => $dir, key => $KEY, clock => sub { $NOW }, %more);
}

sub one_item {
    my ($shop, %more) = @_;
    my ($item) = $shop->donate(items => [{ category => 'books', grade => 'good', price => 150, %more }]);
    return $item;
}

sub path_to {
    my ($place) = @_;
    my %path = (
        donated => [],
        sorted  => [qw(sorted)],
        steamed => [qw(sorted steamed)],
        priced  => [qw(sorted priced)],
        floor   => [qw(sorted priced floor)],
        sold    => [qw(sorted priced floor sold)],
        rag     => [qw(rag)],
    );
    return @{ $path{$place} };
}

sub item_at {
    my ($shop, $place) = @_;
    my $item = one_item($shop);
    $shop->_move($item->{id}, $_) for path_to($place);
    return $item;
}

sub watchdog {
    my ($seconds) = @_;
    $SIG{ALRM} = 'DEFAULT';
    alarm $seconds;
    return;
}

sub child {
    my ($work) = @_;
    my $pid = fork;
    die "fork: $!" unless defined $pid;
    return $pid if $pid;
    $SIG{ALRM} = q{DEFAULT};
    alarm 120;
    my $ok = eval { $work->(); 1 };
    print STDERR "child: $@" unless $ok;
    POSIX::_exit($ok ? 0 : 1);
}

sub reap {
    my ($pid) = @_;
    waitpid $pid, 0;
    return $?;
}

sub snapshot {
    my ($shop, @scan_ids) = @_;
    my $counts = $shop->counts;
    my $total  = 0;
    $total += $_ for values %$counts;
    return {
        counts => $counts,
        items  => [map { $shop->item($_) } 1 .. $total],
        beyond => $shop->item($total + 1),
        seen   => { map { $_ => $shop->_seen($_) } @scan_ids },
        count  => $shop->_seen_count,
    };
}

sub slurp {
    my ($path) = @_;
    open my $in, q{<:raw}, $path or die "$path: $!";
    local $/;
    return scalar <$in>;
}

sub spew {
    my ($path, $bytes) = @_;
    open my $out, q{>:raw}, $path or die "$path: $!";
    print {$out} $bytes;
    close $out or die "$path: $!";
    return;
}

sub record {
    my ($type, $payload) = @_;
    my $body = chr($type) . $payload;
    return pack(q{V V}, length $body, Charity::Shop::_crc32($body)) . $body;
}

sub donate_record {
    my ($id, $time, $bags, $category, $grade, $price) = @_;
    return record(1, pack(q{Q< Q< v C/a C/a V}, $id, $time, $bags, $category, $grade, $price));
}

sub move_record {
    my ($id, $time, $from, $to, $reduced, $price) = @_;
    return record(2, pack(q{Q< Q< C C C V}, $id, $time, $from, $to, $reduced, $price));
}

sub seen_record {
    my ($time, $scan_id) = @_;
    return record(3, pack(q{Q< C/a}, $time, $scan_id));
}

sub group_record {
    my ($count) = @_;
    return record(4, pack(q{V}, $count));
}

sub wait_for_byte {
    my ($handle, $seconds) = @_;
    my $ready = q{};
    vec($ready, fileno($handle), 1) = 1;
    return 0 unless select($ready, undef, undef, $seconds);
    return sysread($handle, my $byte, 1) ? 1 : 0;
}

1;
