#!perl
use 5.010;
use strict;
use warnings;
use Test::More tests => 2;

BEGIN {
    use_ok( 'Charity::Shop' ) || print "Bail out!\n";
}

is( Charity::Shop::_version(), $Charity::Shop::VERSION, 'the engine and the module are one version' );

diag( "Testing Charity::Shop $Charity::Shop::VERSION, Perl $], $^X" );
