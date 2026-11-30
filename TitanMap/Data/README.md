# TitanMap node data

`Nodes.lua` lists herb and ore spawn points (world coordinates, Eastern Kingdoms and Kalimdor).
It is generated from the CMaNGOS Classic world database, https://github.com/cmangos/classic-db,
which is licensed under the GNU General Public License v3.0. This file is a derived work of that
data and is distributed under the same licence (GPL-3.0).

Regenerate it with:

    curl -L -o classic.sql.gz https://github.com/cmangos/classic-db/raw/master/Full_DB/<current file>.sql.gz
    python3 tools/extract_nodes.py classic.sql.gz TitanMap/Data/Nodes.lua

Source snapshot used: ClassicDB_1_12_1_z2815 (downloaded 2026-11-30): 20,327 spawn points, 46 node types.
