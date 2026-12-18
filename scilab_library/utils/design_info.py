
from datetime import datetime

# The blocks whose parameters go into design_info.tab (the ?meta lines of
# the fpg, which casperfpga reads to build its interface objects, e.g.
# fpga.gbes): the tag_list of xps_library/gen_xps_add_design_info.m, as in
# the Simulink flow. Other yellow blocks (gpio, the frontend's xps:ip, ...)
# are left out there too.
tag_list = [
    'xps:xsg', 'xps:bram', 'xps:katadc', 'xps:snap_adc', 'xps:rfdc', 'xps:qdr',
    'xps:sw_reg', 'xps:ten_gbe', 'xps:forty_gbe', 'xps:onehundred_gbe',
    'xps:skarab_adc4x3g_14', 'xps:skarab_adc4x3g_14_byp', 'xps:red_pitaya_adc',
    'xps:adc_4x16g_asnt', 'xps:hmc', 'xps:xil_device',
    'casper:bitsnap', 'casper:dec_fir', 'casper:fft', 'casper:fft_wideband_real',
    'casper:fft_biplex_real_2x', 'casper:fft_biplex_real_4x', 'casper:info',
    'casper:pfb_fir', 'casper:pfb_fir_async', 'casper:pfb_fir_generic',
    'casper:pfb_fir_real', 'casper:snapshot', 'casper:spead_pack',
    'casper:spead_unpack', 'casper:vacc', 'casper:xeng']


def _value_str(sv):
    """A parameter value as the Simulink flow writes it
    (xps_library/+design_info/InfoBlock.m to_table_row): checkboxes as
    on / off, numbers as their value (num2str: 245.76, not 245), spaces as
    '\\_' (the values here went through utils.val_format_conv, which turned
    'on' / 'off' into bools and numbers into int / float)."""
    if isinstance(sv, bool):
        return 'on' if sv else 'off'
    if isinstance(sv, float):
        # repr gives the shortest text that reads back as the value, i.e. the
        # number as it was typed; a whole number is written without '.0'
        return '%d' % sv if sv.is_integer() else repr(sv)
    return str(sv).replace('\n', ' ').replace(' ', '\\_')


def _row(*fields):
    # tab-separated, as the Simulink flow
    return '\t'.join(fields) + '\n'


def gen_design_info(yellow_blocks, proj_name,  fn='design_info.tab', extra=()):
    """extra: further entries (dicts with name, tag and parameters), e.g.
    the casper:* entries of dsp blocks; they are written whatever the tag."""
    used_tags = []
    design_info = []
    entries = [(v, v['tag'] in tag_list) for v in yellow_blocks.values()]
    entries += [(v, True) for v in extra]
    for v, keep in entries:
        if keep:
            if v['tag'] not in used_tags:
                used_tags.append(v['tag'])
            name = v['name']
            tag = v['tag']
            for sk, sv in v.items():
                # we don't need to wirte fullpath, name and tag, or an empty value
                # nor the mark of a block added by utils/embedded_yellow.py
                if sk in ('fullpath', 'name', 'tag', 'embedded_in') or sv is None:
                    continue
                if v['tag'] == 'xps:bram' and sk == 'init_vals':
                    # this is a very special case
                    # TODO: we have to deal with this case in a better way
                    design_info.append(_row(name, tag, sk, '[0:2^%d-1]' % v['addr_width']))
                else:
                    design_info.append(_row(name, tag, sk, _value_str(sv)))
    # system rows of the Simulink flow (+design_info/write_info_table.m):
    # the tags (sorted, as MATLAB's unique), the system name, the build date
    design_info.append(_row('77777', '77777', 'tags', ','.join(sorted(used_tags))))
    design_info.append(_row('77777', '77777', 'system', proj_name))
    t = datetime.now()
    design_info.append(_row('77777', '77777', 'builddate', t.strftime('%d-%b-%Y\\_%H:%M:%S')))
    with open(fn, 'w') as f:
        f.writelines(design_info)
