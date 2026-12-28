function run_reorder_sync_tests(which)
%RUN_REORDER_SYNC_TESTS Repeated-sync regressions for reorder and fft_wideband_real.
% run_reorder_sync_tests          runs everything
% run_reorder_sync_tests('reorder')   only the reorder tests
% run_reorder_sync_tests('fft')       only the fft_wideband_real tests
%
% Run in a configured CASPER/System Generator MATLAB session, e.g.
%   addpath(fullfile(getenv('MLIB_DEVEL_PATH'),'casper_library','Tests'));
%   run_reorder_sync_tests
% The tests build and remove temporary models; no board or saved design is
% needed. Each failure is reported and the runner errors at the end if any
% test failed. These are simulation tests, not timing or hardware checks.
%
% reorder_sync_test: integer-labelled vectors, syncs on enabled samples, with
% and without enable stalls: one-shot, every vector, every two vectors,
% sparse, the old order x length cadence and a boundary move.
% reorder_gap_sync_test: syncs around enable gaps (on the last sample, on the
% gap before the first sample, held through the last sample, an isolated gap
% sync before the last sample as the first sync and after it, and a gap sync
% that moves the boundary), checked by value against the expected vectors.
% Both run over order 1, order 2, in-place (order 3 and 4) and double-buffered
% maps, vector lengths 2 to 16, and map/BRAM latency, BRAM map, lane count,
% data width and fanout variations. In-place maps need a vector length of at
% least 2 x map_latency + 3 (an existing limit), so map_latency 3 uses
% length 16 for them.
% fft_wideband_real_order_test: channel order decoded in every output frame
% from impulse pairs, for per-frame, every-two-frames, legacy, sparse and
% one-shot syncs, with async off and on.
if nargin<1, which='all'; end
o2={[0 4 2 6 1 5 3 7],'o2'}; o3={[0 2 4 6 1 3 5 7],'o3'}; o4={[0 7 1 3 2 5 6 4],'o4'};
o4n16={[0 2 4 6 8 10 12 14 1 3 5 7 9 11 13 15],'o4n16'}; o2n2={[1 0],'o2n2'}; o1={[0 1 2 3],'o1'};
A={}; B={'map_latency','0','bram_latency','1','bram_map','off','n_bits','0'};
C={'map_latency','1','bram_latency','3','n_inputs','2'};
D={'map_latency','3','bram_latency','2','fanout_latency','1'};
% {map, double_buffer, mask overrides, label}
configs={o2,0,A,'A'; o2,0,B,'B'; o2,0,C,'C'; o2,0,D,'D'; ...
  o3,0,A,'A'; o3,0,B,'B'; o3,0,C,'C'; o3,1,A,'A'; o3,1,B,'B'; o3,1,C,'C'; o3,1,D,'D'; ...
  o4,0,A,'A'; o4,0,B,'B'; o4,0,C,'C'; o4n16,0,A,'A'; o4n16,0,D,'D'; ...
  o2n2,0,A,'A'; o2n2,0,B,'B'; o1,0,A,'A'};
tests={};
if any(strcmp(which,{'all','reorder'}))
  for k=1:size(configs,1)
    [m,db,extra,lab]=configs{k,:};
    for stalls=[false true]
      tests(end+1,:)={sprintf('reorder_sync_test %s db=%d %s stalls=%d',m{2},db,lab,stalls), ...
        @() reorder_sync_test(m{1},db,stalls,extra{:})}; %#ok<AGROW>
    end
    places={'valid','gap','held','first_gap_last','iso_gap_last','move_gap'};
    if numel(m{1})<4, places(end)=[]; end
    for p=places
      tests(end+1,:)={sprintf('reorder_gap_sync_test %s db=%d %s %s',m{2},db,lab,p{1}), ...
        @() reorder_gap_sync_test(m{1},db,p{1},extra{:})}; %#ok<AGROW>
    end
  end
end
if any(strcmp(which,{'all','fft'}))
  for f={[9 3 1 0],[7 2 2 0],[7 3 1 0],[9 3 1 1],[7 2 2 1]}
    v=f{1};
    tests(end+1,:)={sprintf('fft_wideband_real_order_test %d %d %d async=%d',v), ...
      @() fft_wideband_real_order_test(v(1),v(2),v(3),logical(v(4)))}; %#ok<AGROW>
  end
end
failed={};
for k=1:size(tests,1)
  fprintf('RUN %s\n',tests{k,1});
  try
    tests{k,2}();
    fprintf('PASS %s\n',tests{k,1});
  catch e
    fprintf('FAIL %s: %s\n',tests{k,1},e.message); failed{end+1}=tests{k,1}; %#ok<AGROW>
  end
end
fprintf('REORDER_SYNC_TESTS passed=%d failed=%d\n',size(tests,1)-numel(failed),numel(failed));
if ~isempty(failed), error('%d test(s) failed:\n%s',numel(failed),strjoin(failed,newline)); end
end
