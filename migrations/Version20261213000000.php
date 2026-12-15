<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

final class Version20261213000000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'New users follow the device light/dark setting (theme "auto"); existing users keep their choice';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("ALTER TABLE user ALTER theme_preference SET DEFAULT 'auto'");
    }

    public function down(Schema $schema): void
    {
        $this->addSql("ALTER TABLE user ALTER theme_preference SET DEFAULT 'light'");
    }
}
