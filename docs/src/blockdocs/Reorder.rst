Reorder
========
| **Block:** Reorder (``reorder``)
| **Block Author**: Aaron Parsons
| **Document Author**: Aaron Parsons

+--------------------------------------------------------------------------+
| .. raw:: html                                                            |
|                                                                          |
|    <div id="toctitle">                                                   |
|                                                                          |
| .. rubric:: Contents                                                     |
|    :name: contents                                                       |
|                                                                          |
| .. raw:: html                                                            |
|                                                                          |
|    </div>                                                                |
|                                                                          |
| -  `Summary <#summary>`__                                                |
| -  `Mask Parameters <#mask-parameters>`__                                |
| -  `Ports <#ports>`__                                                    |
| -  `Description <#description>`__                                        |
| -  `Sync and address state <#sync-and-address-state>`__                  |
+--------------------------------------------------------------------------+

Summary 
--------
Permutes a vector of samples to into the desired order.

Mask Parameters 
----------------

+------------------+------------------+-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------+
| Parameter        | Variable         | Description                                                                                                                                                                                                                                                                                                                                               |
+==================+==================+===========================================================================================================================================================================================================================================================================================================================================================+
| Output Order     | map              | Assuming an input order of 0, 1, 2, ..., this is a vector of the desired output order (e.g. [0 1 2 3]).                                                                                                                                                                                                                                                   |
+------------------+------------------+-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------+
| No. of inputs.   | n\_inputs        | The number of parallel streams to which this reorder should be applied.                                                                                                                                                                                                                                                                                   |
+------------------+------------------+-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------+
| BRAM Latency     | bram\_latency    | The latency of the BRAM buffer.                                                                                                                                                                                                                                                                                                                           |
+------------------+------------------+-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------+
| Map Latency      | map\_latency     | The latency allowed for the combinatorial logic required for mapping a counter to the desired output order. If your permutation can be acheived by simply reordering bits (as is the case for bit reversed order, reverse order, and matrix tranposes with power-of-2 dimensions), a map latency of 0 is appropriate. Otherwise, 1 or 2 is a good idea.   |
+------------------+------------------+-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------+
| Double Buffer    | double\_buffer   | By default, this block uses single buffering (meaning it uses a buffer only the size of the vector, and permutes the data order in place). You can override this by setting this parameter to 1, in which case 2 buffers are used to permute the vector (saving logic resources at the expense of BRAM).                                                  |
+------------------+------------------+-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------+

Ports 
------

+-------------+-------+-------------+-----------------------------------------------------------+
| Port        | Dir   | Data Type   | Description                                               |
+=============+=======+=============+===========================================================+
| sync        | in    | Boolean     | Marks a vector boundary; see Sync and address state.      |
+-------------+-------+-------------+-----------------------------------------------------------+
| en          | in    | Boolean     | Indicates the current input data is valid.                |
+-------------+-------+-------------+-----------------------------------------------------------+
| din         | in    | Inherited   | The data stream(s) to be permuted.                        |
+-------------+-------+-------------+-----------------------------------------------------------+
| sync\_out   | out   | Boolean     | Output vector boundary; see Sync and address state.       |
+-------------+-------+-------------+-----------------------------------------------------------+
| valid       | out   | Boolean     | Indicates the current output data is valid.               |
+-------------+-------+-------------+-----------------------------------------------------------+
| dout        | out   | Inherited   | The permuted data stream(s).                              |
+-------------+-------+-------------+-----------------------------------------------------------+

Description 
------------
Permutes a vector of samples into the desired order. By default, this
block uses a single buffer to do this. As vectors are permuted, the data
placement in memory will go through several orders before it repeats.
For large orders ( > 16) you should consider using double buffering, but
otherwise, this block saves BRAM resources with only a modest increase
in logic resources.

Sync and address state
----------------------

A sync marks a vector boundary. The next enabled sample is element 0 of a
vector. With enable gaps the sync may sit on the last enabled sample of the
previous vector, or on an idle (``en`` low) cycle between that sample and
the first sample of the new vector; these mark the same boundary. A sync may
also be held high across idle cycles and through the last enabled sample of
the previous vector, which is the shape ``sync_out`` of this block and of
``square_transposer`` takes under enable gaps; the enabled cycle that ends
the run marks the boundary. After the first sync, an idle-cycle sync whose
next enabled sample is the last of a vector is read as the start of such a
held sync, so it marks the boundary after that sample. To move the boundary
one sample earlier, put the sync on an enabled sample. (With a vector length
of 2, every idle-cycle sync after the first is therefore on the boundary.)

The first sync, and any sync that moves the boundary, resets the address
state (the counter, the in-place map source and the double-buffer bank), as
before. Output from the vector being read when it arrives, and from the
next one, is not defined, although ``valid`` still follows ``en``. A sync on
the existing boundary leaves the address state alone and only propagates to
``sync_out``. Syncs may therefore arrive every vector, at any multiple of
the vector length, once, or never (vectors then count from power-up), and
the output order is the same. The requirement in `CASPER Memo
#25 <https://github.com/casper-astro/publications/blob/master/Memos/files/sync_memo_v1.pdf>`__
that the sync period be a multiple of order x length is still sufficient
but no longer necessary. Syncs fewer than one vector of enabled samples
apart may merge into one ``sync_out`` pulse.

``sync_out`` timing is unchanged. It is not qualified by ``valid``: the
first valid output at or after the last cycle of a ``sync_out`` pulse is the
last element of the vector before the announced one. For an input sync on
an idle cycle, ``sync_out`` announces the sample after that cycle. An
isolated idle-cycle sync just before the last sample therefore gives a
``sync_out`` one sample earlier than the data boundary; hold the sync
through that sample to keep data framing and the raw ``sync_out`` run
together. When a sync is held from an idle cycle just before the last
sample through that enabled sample, data framing remains aligned, but the
resulting raw ``sync_out`` pulse can still occur entirely during an output
stall, so a downstream block that qualifies ``sync_out`` with ``valid``
(such as ``fft_unscrambler``) may miss that marker.

Single-buffered permutations evolve across vectors. Restarting the address
sequence at an unchanged boundary can read data in the wrong order. On
the in-place path (single buffer, map order above 2), enabled samples still
update the address table, but an aligned sync no longer restarts it from the
identity map. Recovering from a table upset may require a sync that moves
the boundary or FPGA reprogramming. Order-2 and double-buffered paths keep
no such table.

The in-place path needs a vector length of at least ``2 * map_latency + 3``.
Shorter vectors build without error but give wrong output (for example
length 4 at the default map latency of 2). This limit is not changed by the
sync handling above.
