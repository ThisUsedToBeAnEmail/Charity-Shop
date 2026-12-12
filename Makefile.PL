use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;

die "OS unsupported\n" if $^O eq 'MSWin32';

my @sources = sort glob 'src/*.c';
my @headers = sort glob 'include/charity_shop/*.h';
my @objects = map { (my $object = $_) =~ s/\.c\z/\$(OBJ_EXT)/; $object } @sources;

sub MY::postamble {
    my $rules = "CS_HEADERS = @headers\n\n";
    for my $source (@sources) {
        (my $object = $source) =~ s/\.c\z/\$(OBJ_EXT)/;
        $rules .= "$object : $source \$(CS_HEADERS)\n"
                . "\t\$(CCCMD) \$(CCCDLFLAGS) \$(PASTHRU_DEFINE) \$(DEFINE) $source -o \$\@\n\n";
    }
    return $rules;
}

WriteMakefile(
    NAME               => 'Charity::Shop',
    AUTHOR             => 'LNATION <email@lnation.org>',
    VERSION_FROM       => 'lib/Charity/Shop.pm',
    ABSTRACT_FROM      => 'lib/Charity/Shop.pm',
    LICENSE            => 'mit',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '0' },
    TEST_REQUIRES      => { 'Test::More' => '0.88' },
    PREREQ_PM          => {},
    INC                => '-Iinclude',
    OBJECT             => join(' ', '$(BASEEXT)$(OBJ_EXT)', @objects),
    depend             => { '$(BASEEXT)$(OBJ_EXT)' => '$(CS_HEADERS)' },
    macro              => { TARFLAGS => '--format=ustar -c -v -f' },
    dist               => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
    clean              => { FILES => 'src/*.o Charity-Shop-*' },
);
