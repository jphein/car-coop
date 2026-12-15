<?php

namespace App\Command;

use App\Entity\Car;
use App\Entity\User;
use App\Entity\UserType;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\Console\Attribute\AsCommand;
use Symfony\Component\Console\Command\Command;
use Symfony\Component\Console\Input\InputArgument;
use Symfony\Component\Console\Input\InputInterface;
use Symfony\Component\Console\Input\InputOption;
use Symfony\Component\Console\Output\OutputInterface;
use Symfony\Component\Console\Style\SymfonyStyle;

/**
 * Creates the cars listed in a JSON file for an existing user, who becomes the admin of each car.
 * Idempotent: a car whose name the user is already a member of is left alone. Run by hand, never on start-up.
 *
 *   php bin/console app:cars:seed deploy/seed/techporch-cars.json --owner=someone@example.org [--dry-run]
 *
 * File format: [{"name": "...", "vendor": "...", "make": "...", "mileage": 0, "unit": "mi", "currency": "USD", "fuel": "electric"}, ...]
 */
#[AsCommand(name: 'app:cars:seed', description: 'Create the cars in a JSON file for an existing user (idempotent)')]
class SeedCarsCommand extends Command
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
        parent::__construct();
    }

    protected function configure(): void
    {
        $this
            ->addArgument('file', InputArgument::REQUIRED, 'JSON file with the cars')
            ->addOption('owner', null, InputOption::VALUE_REQUIRED, 'E-mail address of an existing, verified user')
            ->addOption('dry-run', null, InputOption::VALUE_NONE, 'Show what would be created');
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $io     = new SymfonyStyle($input, $output);
        $email  = (string) $input->getOption('owner');
        $file   = (string) $input->getArgument('file');
        $dryRun = (bool) $input->getOption('dry-run');

        $user = $this->em->getRepository(User::class)->findOneBy(['email' => $email]);
        if (!$user instanceof User) {
            $io->error('No user with that e-mail address. Register and verify the account first.');
            return Command::FAILURE;
        }

        if (!$user->isVerified()) {
            $io->error('That account has not verified its e-mail address yet.');
            return Command::FAILURE;
        }

        $rows = is_file($file) ? json_decode((string) file_get_contents($file), true) : null;
        if (!is_array($rows)) {
            $io->error('Cannot read a JSON list of cars from the file.');
            return Command::FAILURE;
        }

        $owned = [];
        foreach ($user->getCars() as $car) {
            $owned[$car->getName()] = true;
        }

        $created = 0;
        foreach ($rows as $i => $row) {
            $name = is_array($row) ? trim((string) ($row['name'] ?? '')) : '';
            if ($name === '' || mb_strlen($name) > 30) {
                $io->error(sprintf('Row %d: "name" is required and at most 30 characters.', $i));
                return Command::FAILURE;
            }
            if (isset($owned[$name])) {
                $io->writeln(sprintf('exists   %s', $name));
                continue;
            }

            $io->writeln(sprintf('%s  %s', $dryRun ? 'would create' : 'created     ', $name));
            if (!$dryRun) {
                $car = (new Car())
                    ->setName($name)
                    ->setVendor($row['vendor'] ?? null)
                    ->setMake($row['make'] ?? null)
                    ->setMileage((int) ($row['mileage'] ?? 0))
                    ->setMilageUnit($row['unit'] ?? 'km')
                    ->setCurrency($row['currency'] ?? 'EUR')
                    ->setFuelType($row['fuel'] ?? null);

                $crew = (new UserType())->setName('Crew')->setPricePerUnit(0.0)->setAdmin(true)->setFixed(true);
                $car->addUserType($crew);
                $crew->addUser($user);
                $retired = (new UserType())->setName('Retired')->setPricePerUnit(0.0)->setActive(false)->setAdmin(false)->setFixed(true);
                $car->addUserType($retired);
                $this->em->persist($car);
                $this->em->persist($crew);
                $this->em->persist($retired);
            }
            $owned[$name] = true;
            ++$created;
        }

        if (!$dryRun) {
            $this->em->flush();
        }
        $io->success(sprintf('%d car(s) %s.', $created, $dryRun ? 'would be created' : 'created'));

        return Command::SUCCESS;
    }
}
