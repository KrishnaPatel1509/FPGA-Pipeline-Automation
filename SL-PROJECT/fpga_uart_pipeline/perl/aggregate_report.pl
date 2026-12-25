#!/usr/bin/env perl

use strict;
use warnings;

use File::Basename;
use Cwd qw(abs_path);
use Getopt::Long;
use POSIX qw(strftime);
use File::Path qw(make_path);

my $log_dir = "logs";
my $output_dir = "logs";
my $output_file = "";

GetOptions(
    "log-dir=s"    => \$log_dir,
    "output-dir=s" => \$output_dir,
    "output=s"     => \$output_file,
) or die "Usage: $0 --log-dir=DIR [--output-dir=DIR] [--output=FILE]\n";

$log_dir = abs_path($log_dir) // $log_dir;
$output_dir = abs_path($output_dir) // $output_dir;

unless ($output_file) {
    my $ts = strftime("%Y-%m-%d_%H-%M-%S", localtime);
    $output_file = "$output_dir/master_report_$ts.txt";
}

my $csv_file = $output_file;
$csv_file =~ s/\.txt$/.csv/;

make_path($output_dir) unless -d $output_dir;

print "=" x 65 . "\n";
print " Perl Aggregator -- FPGA UART Regression Report\n";
print " Log directory : $log_dir\n";
print " Output report : $output_file\n";
print " Output CSV    : $csv_file\n";
print "=" x 65 . "\n\n";

my @runs;

my @json_files = sort glob("$log_dir/parsed_*.json");

print "[INFO] Found " . scalar(@json_files) . " synthesis result file(s).\n";

foreach my $jf (@json_files) {
    my %run;

    open(my $fh, "<", $jf) or do {
        warn "[WARNING] Cannot open $jf: $!\n";
        next;
    };

    my $content = do { local $/; <$fh> };
    close($fh);

    for my $field (qw(timestamp project device compile_status timing_status source_summary)) {
        if ($content =~ /"$field"\s*:\s*"([^"]*)"/) {
            $run{$field} = $1;
        } else {
            $run{$field} = "N/A";
        }
    }

    for my $field (qw(worst_slack_ns fmax_mhz lut_count register_count total_le le_utilization)) {
        if ($content =~ /"$field"\s*:\s*([-?\d.]+)/) {
            $run{$field} = $1;
        } else {
            $run{$field} = "N/A";
        }
    }

    $run{source_file} = basename($jf);

    push @runs, \%run;
}

my %uart_results;

my @uart_json_files = sort glob("$log_dir/uart_result_*.json");

print "[INFO] Found " . scalar(@uart_json_files) . " UART test result file(s).\n";

foreach my $ujf (@uart_json_files) {
    open(my $fh, "<", $ujf) or do {
        warn "[WARNING] Cannot open $ujf: $!\n";
        next;
    };

    my $content = do { local $/; <$fh> };
    close($fh);

    my %ures;

    if ($content =~ /"timestamp"\s*:\s*"([^"]*)"/) {
        $ures{timestamp} = $1;
    }

    if ($content =~ /"overall_status"\s*:\s*"([^"]*)"/) {
        $ures{overall_status} = $1;
    }

    if ($content =~ /"echo_pass_rate"\s*:\s*"([^"]*)"/) {
        $ures{echo_pass_rate} = $1;
    }

    if ($content =~ /"overrun_status"\s*:\s*"([^"]*)"/) {
        $ures{overrun_status} = $1;
    }

    if ($content =~ /"dropped_bytes"\s*:\s*(\d+)/) {
        $ures{dropped_bytes} = $1;
    }

    my $date_key = substr($ures{timestamp} // "", 0, 10);

    $uart_results{$date_key} = \%ures;
}

my %fault_counts;

my @log_files = sort glob("$log_dir/uart_test_*.log");

print "[INFO] Found " . scalar(@log_files) . " UART test log file(s).\n\n";

foreach my $lf (@log_files) {
    open(my $fh, "<", $lf) or do {
        warn "[WARNING] Cannot open $lf: $!\n";
        next;
    };

    my $fault_count = 0;
    my $log_date = "";

    while (my $line = <$fh>) {
        if (!$log_date && $line =~ /\[(\d{4}-\d{2}-\d{2})/) {
            $log_date = $1;
        }

        $fault_count++ if $line =~ /FAULT=/;
    }

    close($fh);

    $fault_counts{$log_date} += $fault_count if $log_date;
}

open(my $out_fh, ">", $output_file)
    or die "[ERROR] Cannot write to $output_file: $!\n";

open(my $csv_fh, ">", $csv_file)
    or die "[ERROR] Cannot write to $csv_file: $!\n";

my $report_ts = strftime("%Y-%m-%d %H:%M:%S", localtime);

my $header = <<"HEADER";
================================================================================
  FPGA UART VERIFICATION PIPELINE -- MASTER REGRESSION REPORT
  Generated : $report_ts
  Log dir   : $log_dir
================================================================================

SUMMARY TABLE:
HEADER

print $out_fh $header;
print $header;

my $col_fmt = "%-4s  %-20s  %-10s  %-10s  %-7s  %-6s  %-15s  %-8s\n";
my $sep_line = "-" x 90 . "\n";

my $table_header = sprintf(
    $col_fmt,
    "Run#",
    "Timestamp",
    "Slack(ns)",
    "Fmax(MHz)",
    "Timing",
    "LUTs",
    "UART_Status",
    "Faults"
);

print $out_fh $sep_line;
print $out_fh $table_header;
print $out_fh $sep_line;

print $sep_line;
print $table_header;
print $sep_line;

print $csv_fh "Run,Timestamp,SlackNs,FmaxMHz,TimingStatus,LUTs,LEUtil,UART_Status,Faults,EchoPassRate,OverrunStatus\n";

my $run_num = 0;
my $total_pass = 0;
my $total_fail = 0;
my $total_faults = 0;
my @slack_values;

foreach my $run (@runs) {
    $run_num++;

    my $ts = $run->{timestamp} // "unknown";
    my $date_key = substr($ts, 0, 10);

    my $uart_ref = $uart_results{$date_key} // {};

    my $uart_status = $uart_ref->{overall_status} // "NOT_RUN";
    my $echo_rate = $uart_ref->{echo_pass_rate} // "N/A";
    my $overrun_stat = $uart_ref->{overrun_status} // "N/A";

    my $faults = $fault_counts{$date_key} // 0;

    $total_faults += $faults;

    my $slack = $run->{worst_slack_ns} // "N/A";

    if (defined $slack && $slack =~ /^-?[\d.]+$/) {
        push @slack_values, $slack;
    }

    my $timing_status = $run->{timing_status} // "UNKNOWN";

    my $run_status =
        ($timing_status eq "PASS" && $uart_status ne "FAIL")
        ? "PASS"
        : "FAIL";

    $total_pass++ if $run_status eq "PASS";
    $total_fail++ if $run_status eq "FAIL";

    my $row = sprintf(
        $col_fmt,
        $run_num,
        substr($ts, 0, 19),
        $slack,
        $run->{fmax_mhz} // "N/A",
        $timing_status,
        $run->{lut_count} // "N/A",
        $uart_status,
        $faults
    );

    print $out_fh $row;
    print $row;

    printf $csv_fh "%d,%s,%s,%s,%s,%s,%s,%s,%d,%s,%s\n",
        $run_num,
        $ts,
        $slack // "",
        $run->{fmax_mhz} // "",
        $timing_status,
        $run->{lut_count} // "",
        $run->{le_utilization} // "",
        $uart_status,
        $faults,
        $echo_rate,
        $overrun_stat;
}

print $out_fh $sep_line;
print $sep_line;

my ($min_slack, $max_slack, $avg_slack) = ("N/A", "N/A", "N/A");

if (@slack_values) {
    my @sorted = sort { $a <=> $b } @slack_values;

    $min_slack = $sorted[0];
    $max_slack = $sorted[-1];

    my $sum = 0;
    $sum += $_ for @slack_values;

    $avg_slack = sprintf(
        "%.3f",
        $sum / scalar(@slack_values)
    );
}

my $pass_rate =
    $run_num > 0
    ? sprintf("%.1f%%", ($total_pass / $run_num) * 100)
    : "N/A";

my $timing_interpretation =
    $min_slack ne "N/A" && $min_slack < 0
    ? "TIMING VIOLATIONS DETECTED -- reduce clock speed or optimize RTL"
    : "All runs meet timing";

my $summary_block = <<"SUMMARY";

STATISTICS:

  Total runs         : $run_num
  Passed             : $total_pass
  Failed             : $total_fail
  Total faults found : $total_faults
  Pass rate          : $pass_rate

TIMING TREND:

  Worst slack (min)  : $min_slack ns
  Best slack  (max)  : $max_slack ns
  Average slack      : $avg_slack ns
  Interpretation     : $timing_interpretation

FAULT DETECTION:

  Total UART faults logged across all runs: $total_faults
  (Combine with LEDR LED observations for complete fault picture)

NEXT STEPS:

  - If timing fails: try lower clock constraint in uart_project.sdc
  - If echo test fails: check RS-232 cable, baud rate, and pin assignments
  - If overrun not detected: increase --burst-size in uart_live_test.py

================================================================================
  Report complete. Use this table in your project writeup / interview demo.
================================================================================
SUMMARY

print $out_fh $summary_block;
print $summary_block;

close($out_fh);
close($csv_fh);

print "\n[Done] Master report written to:\n";
print "       Text: $output_file\n";
print "       CSV : $csv_file\n";
print "       Both files are ready for your project report / presentation.\n";