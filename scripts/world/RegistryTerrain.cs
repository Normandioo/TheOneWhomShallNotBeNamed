using System;
using System.Collections.Generic;
using System.Linq;
using Godot;

namespace Evron;

public partial class Registry
{
    private const string TerrainTilesMigration = """
        create table terrain_tile(
            tile integer primary key,
            w integer not null,
            h integer not null,
            data blob not null
        );
        """;

    /// O relevo editado por data (A06): cada bloco de 64 px guarda uma versão por data do mundo em que foi editado (t = data do
    /// acontecimento; recorded_at = quando foi gravado). O estado numa data é, em cada bloco, a última versão até ela; sem versão, o Gleba.
    /// As edições de antes desta migração não têm data: valem desde sempre (Always).
    private const string TerrainVersionsMigration = """
        create table terrain_version(
            tile integer not null,
            t integer not null,
            w integer not null,
            h integer not null,
            data blob not null,
            recorded_at integer not null default (unixepoch()),
            primary key (tile, t));
        insert into terrain_version(tile, t, w, h, data) select tile, -9223372036854775808, w, h, data from terrain_tile;
        drop table terrain_tile;
        """;

    /// Grava as edições pendentes como a versão da data t (o presente em que foram feitas). Na mesma data, a versão é substituída.
    public bool SaveTerrain(Terrain terrain, long t)
    {
        if (terrain.EditedTiles.Count == 0) return true;
        try
        {
            _db.Tx(() =>
            {
                foreach (int tile in terrain.EditedTiles)
                    _db.Run("insert into terrain_version(tile, t, w, h, data) values (@0, @1, @2, @3, @4) " +
                        "on conflict(tile, t) do update set w = @2, h = @3, data = @4, recorded_at = unixepoch()",
                        tile, t, terrain.Size.X, terrain.Size.Y, terrain.PackEditedTile(tile));
                return true;
            });
            terrain.EditedTiles.Clear();
            return true;
        }
        catch (Exception err)
        {
            GD.PushError($"Não consegui gravar o relevo: {err.Message}");
            return false;
        }
    }

    /// Ao abrir: o relevo do presente (a última versão de cada bloco). Guarda antes o Gleba de cada bloco, para as consultas.
    public bool LoadTerrain(Terrain terrain)
    {
        try
        {
            var rows = LatestTerrain(Forever, terrain.Size);
            foreach (var (tile, data) in rows)
                if (data != null && !terrain.ValidEditedTile(tile, data))
                    throw new InvalidOperationException("bloco de relevo inválido ou de outra grade");
            foreach (var (tile, data) in rows)
            {
                terrain.KeepBase(tile);
                if (data != null) terrain.RestoreEditedTile(tile, data);
            }
            return true;
        }
        catch (Exception err)
        {
            GD.PushError($"Não consegui carregar o relevo: {err.Message}");
            return false;
        }
    }

    /// Mostra o relevo da data t (Forever = o presente gravado). Não marca nada como editado: consultar não muda o presente.
    /// Grave as edições pendentes antes (SaveTerrain), ou elas se perdem ao trocar de data.
    public bool ShowTerrainAt(Terrain terrain, long t)
    {
        try
        {
            foreach (var (tile, data) in LatestTerrain(t, terrain.Size))
                if (data == null || terrain.ValidEditedTile(tile, data))
                    terrain.RestoreEditedTile(tile, data ?? terrain.BaseTile(tile));
            return true;
        }
        catch (Exception err)
        {
            GD.PushError($"Não consegui mostrar o relevo da data: {err.Message}");
            return false;
        }
    }

    /// As datas em que o relevo mudou (para a linha do tempo e os testes).
    public long[] TerrainDates() =>
        _db.Rows("select distinct t from terrain_version order by t").Select(r => Convert.ToInt64(r[0])).ToArray();

    // Cada bloco que tem alguma versão, com a última até t (null = nenhuma até t: vale o Gleba). Da grade errada, falha.
    private List<(int Tile, byte[]? Data)> LatestTerrain(long t, Vector2I size)
    {
        var list = new List<(int, byte[]?)>();
        foreach (var row in _db.Rows(
            "select k.tile, v.w, v.h, v.data from (select distinct tile from terrain_version) k " +
            "left join terrain_version v on v.tile = k.tile and v.t = (select max(t) from terrain_version where tile = k.tile and t <= @0)", t))
        {
            if (row[3] is byte[] && (Convert.ToInt32(row[1]) != size.X || Convert.ToInt32(row[2]) != size.Y))
                throw new InvalidOperationException("bloco de relevo de outra grade");
            list.Add((Convert.ToInt32(row[0]), row[3] as byte[]));
        }
        return list;
    }
}
