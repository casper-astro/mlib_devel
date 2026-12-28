function fft_wideband_real_order_test(FFTSize,n_inputs,n_streams,async)
%FFT_WIDEBAND_REAL_ORDER_TEST Check channel order and frame contents across sync cadences.
% Run in a configured CASPER/System Generator session. No board or saved model.
% With async true, en has gaps, syncs sit on enabled samples (the last sample
% of a frame) and output is read on dvalid. Output syncs are then checked
% for syncs at least two frames apart; with a sync every frame the
% unscrambler can drop a marker when a gap falls before a frame's last
% sample, which is not changed here, so only the data is checked.
if nargin==0, FFTSize=9; n_inputs=3; n_streams=1; end
if nargin<4, async=false; end
onoff={'off','on'};
nb=FFTSize-n_inputs; F=2^nb; M=F*nb/gcd(nb,n_inputs-1);
N=2^FFTSize; lanes=2^(n_inputs-1); channels=N/2;
work=tempname; mkdir(work); [~,name]=fileparts(work); model=['order_' name];
original=pwd; cleanup=onCleanup(@()finish(model,original,work)); %#ok<NASGU>
cd(work); load_system('xbsIndex_r4'); load_system('casper_library_ffts');
new_system(model); set_param(model,'Solver','FixedStepDiscrete','FixedStep','1');
attach_hub(model,work);
add_block('casper_library_ffts/fft_wideband_real',[model '/dut']);
set_param([model '/dut'],'LinkStatus','inactive','FFTSize',num2str(FFTSize), ...
  'n_inputs',num2str(n_inputs),'n_streams',num2str(n_streams), ...
  'async',onoff{1+async},'unscramble','on','input_bit_width','18','bin_pt_in','17', ...
  'add_latency','4','mult_latency','2','bram_latency','2','conv_latency','1');
% Check the period against the actual elaborated reorder maps, independently
% of the closed form used to choose the stimulus.
blocks=find_system([model '/dut'],'LookUnderMasks','all','FollowLinks','on','MaskType','reorder');
required=1;
for k=1:numel(blocks)
  map=str2num(get_param(blocks{k},'map')); %#ok<ST2NM>
  assert(strcmp(get_param(blocks{k},'double_buffer'),'0'));
  order=compute_order(map);
  if order>1, required=lcm(required,order*numel(map)); end
end
% The closed form matches the current internal FFT maps; update it with them.
assert(required==M,'Unexpected reorder cadence');
fprintf('FFT_ORDER_MODEL_READY FFTSize=%d n_inputs=%d n_streams=%d async=%d M=%d\n',FFTSize,n_inputs,n_streams,async,M);
source(model,'sync','sync_stim','Boolean'); add_line(model,'sync/1','dut/1');
add_block('xbsIndex_r4/Constant',[model '/shift'],'const','0','gui_display_data_type','Fixed-point','arith_type','Unsigned', ...
  'n_bits',num2str(FFTSize),'bin_pt','0','explicit_period','on','period','1');
add_line(model,'shift/1','dut/2');
for s=0:n_streams-1
  for q=0:2^n_inputs-1
    tag=sprintf('data_%d_%d',s,q); source(model,tag,tag,'Signed');
    add_line(model,[tag '/1'],sprintf('dut/%d',3+s*2^n_inputs+q));
  end
end
logtap(model,'sync_in','sync/1'); logtap(model,'sync_out','dut/1');
if async
  source(model,'en','en_stim','Boolean'); add_line(model,'en/1',sprintf('dut/%d',port(model,'Inport','en')));
  logtap(model,'dvalid',sprintf('dut/%d',port(model,'Outport','dvalid')));
end
for s=0:n_streams-1
  for l=0:lanes-1
    for half=0:1
      tag=sprintf('out_%d_%d_%d',s,l,half);
      add_block('xbsIndex_r4/Slice',[model '/' tag '_slice'],'nbits','18', ...
        'mode','Lower Bit Location + Width','base0','LSB of Input','bit0',num2str(18*half));
      add_line(model,sprintf('dut/%d',2+s*lanes+l),[tag '_slice/1']);
      logtap(model,tag,[tag '_slice/1']);
    end
  end
end
T=12*M+1200; if async, T=ceil(1.5*T); end
t=(0:T)'; first=F-1; en=ones(size(t));
if async, en(mod(t,7)==3 | mod(t,11)==5)=0; end
count=cumsum(en)-1;   % enabled-sample index
cases={'per_frame',F; 'two_frames',2*F; 'legacy_cadence',M; 'sparse',2*M; 'one_shot',Inf};
for c=1:size(cases,1)
  sync=zeros(size(t));
  if isinf(cases{c,2}), times=first; else, times=first:cases{c,2}:count(end)-2*M; end
  sync(en==1 & ismember(count,times))=1; pair=cell(1,2);
  for j=1:2
    sim_in=Simulink.SimulationInput(model); sim_in=sim_in.setVariable('sync_stim',[t sync]);
    if async, sim_in=sim_in.setVariable('en_stim',[t en]); end
    for s=0:n_streams-1
      for q=0:2^n_inputs-1
        data=zeros(size(t));
        % Distinct stream amplitudes also detect stream swaps or duplication.
        if q==j
          impulses=en==1 & mod(count,F)==1;
          data(impulses)=0.125/(s+1)*(1+mod(floor(count(impulses)/F),3))/4;
        end
        tag=sprintf('data_%d_%d',s,q); sim_in=sim_in.setVariable(tag,[t data]);
      end
    end
    sim_in=sim_in.setModelParameter('SignalLogging','on','SignalLoggingName','logsout','StopTime',num2str(T));
    result=sim(sim_in); logs=result.logsout;
    si=find(values(logs,'sync_in')==1); so=find(values(logs,'sync_out')==1);
    assert(~isempty(so),'No output sync');
    if async
      % output on dvalid cycles only; sync_out is gated by dvalid
      vi=find(values(logs,'dvalid')==1); latency=NaN;
      if cases{c,2}>=2*F
        assert(numel(so)==numel(si),'Sync pulses were lost or added: %d in, %d out',numel(si),numel(so));
      end
    else
      vi=(1:numel(t))';
      if c==1 && j==1, latency=so(1)-si(1); end
      expected=si+latency; expected=expected(expected<=numel(t));
      assert(isequal(so(:),expected(:)),'Sync pulses were lost, added, or misaligned');
    end
    p1=find(vi==so(1)); assert(~isempty(p1),'Output sync on an invalid cycle');
    starts=p1+1:F:numel(vi)-F+1;
    data=zeros(F,lanes,numel(starts),n_streams);
    for s=0:n_streams-1
      for l=0:lanes-1
        hi=values(logs,sprintf('out_%d_%d_1',s,l));
        lo=values(logs,sprintf('out_%d_%d_0',s,l));
        z=(mod(hi+2^17,2^18)-2^17)+1i*(mod(lo+2^17,2^18)-2^17); z=z(vi);
        for f=1:numel(starts), data(:,l+1,f,s+1)=z(starts(f):starts(f)+F-1); end
      end
    end
    pair{j}=data;
  end
  % Adjacent input impulses differ by one time sample. Their phase ratio
  % identifies the frequency bin independently in EVERY frame and output slot.
  k=mod(round(-angle(pair{2}.*conj(pair{1}))*N/(2*pi)),N);
  expected=reshape(0:channels-1,lanes,F).';
  good=(k==expected); matches=reshape(sum(sum(good,1),2),[],n_streams);
  assert(all(matches(:)==channels),'Wrong channel order: %s',cases{c,1});
  for s=1:n_streams
    amplitude=abs(pair{1}(:,:,:,s))/2^17;
    expected_amplitude=reshape(0.125/s*(1+mod(1:size(amplitude,3),3))/4,1,1,[]);
    deviation=abs(amplitude-expected_amplitude);
    assert(max(deviation(:))<0.002,'Wrong stream or frame amplitude');
  end
  fprintf('FFT_ORDER_CASE %s PASS FFTSize=%d n_inputs=%d n_streams=%d async=%d period=%g matched=%d..%d/%d frames=%d L=%g\n', ...
    cases{c,1},FFTSize,n_inputs,n_streams,async,cases{c,2},min(matches(:)),max(matches(:)),channels,size(matches,1),latency);
end
fprintf('FFT_ORDER_TEST_PASS FFTSize=%d n_inputs=%d n_streams=%d async=%d\n',FFTSize,n_inputs,n_streams,async);
end

function source(model,name,variable,arithmetic)
add_block('simulink/Sources/From Workspace',[model '/' name '_source'], ...
  'VariableName',variable,'Interpolate','off','OutputAfterFinalValue','Holding final value','SampleTime','1');
if strcmp(arithmetic,'Boolean')
  add_block('xbsIndex_r4/Gateway In',[model '/' name],'gui_display_data_type','Boolean','arith_type','Boolean','period','1');
elseif strcmp(arithmetic,'Signed')
  add_block('xbsIndex_r4/Gateway In',[model '/' name],'gui_display_data_type','Fixed-point','n_bits','18','bin_pt','17','period','1');
else
  add_block('xbsIndex_r4/Gateway In',[model '/' name],'gui_display_data_type','Fixed-point','arith_type',arithmetic,'n_bits','18','bin_pt','17','period','1');
end
add_line(model,[name '_source/1'],[name '/1']);
end

function logtap(model,name,source)
block=[model '/log_' name]; add_block('xbsIndex_r4/Gateway Out',block);
add_line(model,source,['log_' name '/1']); p=get_param(block,'PortHandles');
set_param(p.Outport(1),'DataLogging','on','DataLoggingNameMode','Custom','DataLoggingName',name);
end

function v=values(logs,name)
v=double(logs.getElement(name).Values.Data(:));
end

function finish(model,original,work)
if bdIsLoaded(model), close_system(model,0); end
cd(original); if isfolder(work), rmdir(work,'s'); end
end

function n=port(model,type,name)
b=find_system([model '/dut'],'LookUnderMasks','all','SearchDepth',1,'BlockType',type);
names=get_param(b,'Name'); k=find(strcmp(names,name));
assert(numel(k)==1,'No %s port %s (have: %s)',type,name,strjoin(names',' '));
n=str2double(get_param(b{k},'Port'));
end

function attach_hub(model, work)
has_hub = (exist('vmchub_set_param', 'file') || exist('vmchub_set_param', 'builtin')) && ...
  (bdIsLoaded('vmcUtilities') || exist('vmcUtilities', 'file') == 4);
if has_hub
  load_system('vmcUtilities');
  hub = [model '/Vitis Model Composer Hub'];
  add_block('vmcUtilities/Vitis Model Composer Hub', hub);
  save_system(model, fullfile(work, [model '.slx']));
  vmchub_set_param(hub, model, 'SelectHardware', 'xczu48dr-ffvg1517-2-e');
else
  add_block('xbsIndex_r4/ System Generator', [model '/ System Generator']);
end
end
